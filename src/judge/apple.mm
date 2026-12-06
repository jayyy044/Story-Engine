// The only Objective-C++ file. Objective-C crib sheet for the lines below:
//   [obj method:arg]        call a method:  obj.method(arg)
//   [X new]                 make an object; freed automatically (ARC, -fobjc-arc)
//   @[a]  /  @{}            a list holding a  /  an empty dictionary
//   nil                     Objective-C's nullptr
//   @autoreleasepool { }    free Vision's temporary objects at the end of the block,
//                           so memory doesn't grow photo after photo
#include "judge/apple.h"

#import <Vision/Vision.h>

std::optional<AppleScore> apple_score(const std::filesystem::path& path) {
  if (@available(macOS 15.0, *)) {
    @autoreleasepool {
      // 1. Our path as Apple's file-location type. nil if it isn't valid UTF-8.
      NSString* text = [NSString stringWithUTF8String:path.c_str()];
      if (!text) return std::nullopt;
      NSURL* url = [NSURL fileURLWithPath:text];

      // 2. Ask Vision for the aesthetics score. It reads the file and turns it upright itself.
      VNCalculateImageAestheticsScoresRequest* request = [VNCalculateImageAestheticsScoresRequest new];
      VNImageRequestHandler* handler = [[VNImageRequestHandler alloc] initWithURL:url options:@{}];
      if (![handler performRequests:@[ request ] error:nil]) return std::nullopt;

      // 3. Read the answer.
      VNImageAestheticsScoresObservation* result = request.results.firstObject;
      if (!result) return std::nullopt;
      return AppleScore{result.overallScore, static_cast<bool>(result.isUtility)};
    }
  }
  return std::nullopt;
}
