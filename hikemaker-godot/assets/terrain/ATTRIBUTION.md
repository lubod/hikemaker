# Terrain3D & Vysoke Tatry DEM Attribution

- **Terrain3D v1.1.0-stable GDExtension (`addons/terrain_3d/`):** Tokisan Games (MIT License) — https://github.com/TokisanGames/Terrain3D
- **Vysoke Tatry Real Elevation DEM (`tatry_dem_2048.r32`):** Gerlachovsky stit / Velicka dolina (`49.164N, 20.134E`, real elevation `896m - 2608m` ASL), sourced from AWS Open Data Terrarium Tiles (Mapzen / Copernicus EU-DEM & SRTM).
- **Western & High Tatras 1:1 (`tatry/`), Low Tatras 1:1 (`nizke_tatry/`) and Slovak Paradise 1:1 (`slovensky_raj/`):**
  - Elevation of the Slovak side (`dem_*.bin`): **ÚGKK SR DMR 5.0** (LiDAR, CC BY 4.0) via INSPIRE WCS 2.0.1 (`inspirews.skgeodesy.sk`), reduced to 5 m, in the Slovak Paradise to 2.5 m.
  - Elevation of the Polish side and of the distant land (`dem_*.bin`, `horizon_*.bin`): **AWS Terrain Tiles** (Terrarium), EU-DEM produced using Copernicus data and information funded by the European Union, SRTM and GMTED2010 courtesy of the U.S. Geological Survey; https://github.com/tilezen/joerd/blob/master/docs/attribution.md
  - Trails, tarns, waterfalls, peaks, huts, lifts, guideposts, ladders, footbridges, streams (`map.json`) and land cover (`cover.bin`): © **OpenStreetMap contributors** via Overpass API. Both files are databases derived from OpenStreetMap and stay under the [**ODbL 1.0**](https://opendatacommons.org/licenses/odbl/1-0/), also when you change them.
- **Velická dolina & Téryho chata 1:1 Real Routes (`velicka_*`, `teryho_*`):**
  - High-resolution elevation: **ÚGKK SR DMR 5.0** (1 m LiDAR, CC BY 4.0) via INSPIRE WCS 2.0.1 (`inspirews.skgeodesy.sk`).
  - Hiking routes (KST), service roads, tarns, waterfalls, peaks, guideposts: © **OpenStreetMap contributors** via Overpass API. The `*_real.json` files are databases derived from OpenStreetMap and stay under the [**ODbL 1.0**](https://opendatacommons.org/licenses/odbl/1-0/), also when you change them.
