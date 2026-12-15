# Card photo credits

The start screen's four conveyor cards come from this folder; `tools/bake_card.py` shades them to ASCII at build time. They
are kept apart from `docs/design/assets/photos/` on purpose: the engine checks (`--check-engine`) run on that folder, and
their counts would change.

- **Unsplash.** Each photo page said "Free to use under the Unsplash License" (not Unsplash+): hiker-ridge checked on
  2026-12-14, the other two on 2026-12-15. Each file is the `images.unsplash.com` image at w=1600, unedited.
- **Pexels.** The photo page showed "Free", linking to the Pexels License, checked on 2026-12-15. The file is the CDN image
  at w=1600, unedited.
- The files are not cropped. The bake crops car-road-01 lower than the centre (80% of the way down) when it makes the card.

| file | photographer | photo page URL | licence | image fetched |
|---|---|---|---|---|
| hiker-ridge.jpg | NEOM | https://unsplash.com/photos/hiker-in-silhouette-on-rocky-ridge-0SUho_B0nus | Unsplash License (https://unsplash.com/license) | `images.unsplash.com`, w=1600 |
| car-road-01.jpg | Thomas Despeyroux | https://unsplash.com/photos/CH48HIaiT88 | Unsplash License (https://unsplash.com/license) | https://images.unsplash.com/photo-1555832438-e6ada221ff4d?w=1600&q=85&fm=jpg |
| silhouette-sunset-03.jpg | PICSAR | https://unsplash.com/photos/silhouette-of-a-person-enjoying-the-sunset-UmFa4sGknWw | Unsplash License (https://unsplash.com/license) | https://images.unsplash.com/photo-1748976213433-d809c77b177a?w=1600&q=85&fm=jpg |
| ferris-dusk-05.jpg | Harsh Limbachiya | https://www.pexels.com/photo/ferris-wheel-at-sunset-25526181/ | Pexels License (https://www.pexels.com/license/) | https://images.pexels.com/photos/25526181/pexels-photo-25526181.jpeg?auto=compress&cs=tinysrgb&w=1600 |
