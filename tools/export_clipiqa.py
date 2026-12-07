# Makes models/clipiqa_img.onnx: the image half of CLIP-IQA+ (pyiqa's "clipiqa+"),
# for src/judge/clip.cpp. Run once; the 153 MB result is git-ignored and published as a
# GitHub Release, so a clone only needs tools/get_model.sh.
#
#   python3 -m venv tools/.venv && tools/.venv/bin/pip install pyiqa==0.1.17 onnx
#   tools/.venv/bin/python tools/export_clipiqa.py
#
# Tested with pyiqa 0.1.17 and torch 2.15 (ONNX opset 17). ONNX Runtime scores matched
# PyTorch within 0.000004. Licences: IQA-PyTorch PolyForm Noncommercial 1.0.0,
# CLIP-IQA S-Lab 1.0, OpenAI CLIP MIT; copies ship with the Release.
#
# Why "image half": CLIP-IQA+ compares the photo with 2 learned text prompts
# ("good photo" / "bad photo"). Those never change, so they are computed here once
# and baked in, and only the image side goes into the file.
# Input "image": 1 x 3 x h x w floats, RGB 0..1, any h and w. Output "score": 1 x 1, 0..1.
# Output "embed": 1 x 1024, unit length; photos that look alike have nearby embeds.
import os
import pyiqa
import torch

torch.set_grad_enabled(False)
net = pyiqa.create_metric("clipiqa+", device="cpu").net.eval()
clip = net.clip_model[0]
text = net.prompt_learner(clip).detach()  # the 2 prompts as vectors, 2 x 1024


class ImageOnly(torch.nn.Module):
    def __init__(self):
        super().__init__()
        self.clip = clip
        self.register_buffer("text", text)
        self.register_buffer("mean", net.default_mean.clone())
        self.register_buffer("std", net.default_std.clone())

    def forward(self, x):
        x = (x - self.mean) / self.std
        logits, _ = self.clip(x, None, text_features=self.text, pos_embedding=net.pos_embedding)
        # softmax over (good, bad); the score is the "good" share
        return logits.reshape(logits.shape[0], -1, 2).softmax(dim=-1)[..., 0].mean(dim=1, keepdim=True)


out = os.path.join(os.path.dirname(__file__), "..", "models", "clipiqa_img.onnx")
os.makedirs(os.path.dirname(out), exist_ok=True)
torch.onnx.export(ImageOnly().eval(), (torch.rand(1, 3, 768, 576),), out,
                  input_names=["image"], output_names=["score"],
                  dynamic_axes={"image": {2: "h", 3: "w"}}, opset_version=17, dynamo=False)
# Also hand out the image's description: CLIP's 1024 numbers (unit length), computed
# inside anyway. The exporter names that tensor /clip/Div_output_0; expose it as "embed".
import onnx
m = onnx.load(out)
hidden = "/clip/Div_output_0"
assert any(hidden in n.output for n in m.graph.node), f"{hidden} not found: torch exporter renamed it"
for n in m.graph.node:
    n.input[:] = ["embed" if t == hidden else t for t in n.input]
    n.output[:] = ["embed" if t == hidden else t for t in n.output]
m.graph.output.append(onnx.helper.make_tensor_value_info("embed", onnx.TensorProto.FLOAT, None))
onnx.save(m, out)
print("wrote", os.path.normpath(out))
