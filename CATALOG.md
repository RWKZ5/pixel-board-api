# Pixel Board API — Drawing catalog

## Live catalog routes

The catalog is fetched on demand from the NekosBest v2 API. The service does not download, archive, or cache image assets. Responses use `Cache-Control: no-store`, and artist/source metadata is preserved.

- `GET /catalog/categories` — discovers current PNG image categories.
- `GET /catalog/:category?amount=20` — fetches 1–20 images for one category.
- `GET /catalog/search?query=...&category=neko&amount=20` — searches image metadata (`type=1`).
- `GET /convert?url=...&mode=1|2|3` — converts a selected image to a 66×42 RGB/alpha/HSV matrix.

The catalog endpoints return image URLs and attribution metadata; they do not return the image files. Convert only the image the player actually selects. Do not repeatedly poll or bulk-download assets.

## Roblox client flow

1. Request `/catalog/categories` when the catalog screen opens.
2. Display the returned categories.
3. Request `/catalog/{category}?amount=20` when a category is selected.
4. Show the returned images as a page/batch, retaining `artist_name`, `artist_href`, and `source_url`.
5. A “Load more” action requests another batch; deduplicate by `url` in the client.
6. When the player selects one image, call `/convert` once and use the returned matrices. The converter preserves the source aspect ratio with transparent padding instead of stretching it to fill the board. `matrix` contains RGB, `alpha_matrix` contains per-pixel opacity, and `hsv_matrix` contains normalized `[hue, saturation, value]` values (0–1) for mapping colors onto the board's hue wheel and brightness control. RGB/alpha fields remain available for older clients.

## Current conversion modes

- `mode=1`: original image; no background processing.
- `mode=2`: flood-fill near-white/transparent regions connected to the image edge and make them transparent.
- `mode=3`: same edge-connected background detection, but replace detected background with opaque black.

Important: mode 2/3 is a simple near-white edge flood-fill, not AI background removal. It may miss non-white backgrounds or white regions enclosed inside the subject.

## Attribution and usage

NekosBest's terms state that assets remain owned by their respective creators, commercial use is prohibited, and bulk downloading/rehosting/scraping is prohibited. Use the live endpoints within their documented limits, preserve creator/source credits, and review the provider's current terms before deploying this in a monetized experience.

- API docs: https://docs.nekos.best/getting-started/api-endpoints.html
- Terms: https://docs.nekos.best/legal/tos
