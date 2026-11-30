"""把內政部「全臺灣 20 公尺網格數值地形模型 DTM」切成後端用的小圖塊。

下載：政府資料開放平臺「2025年版全臺灣20公尺網格數值地形模型DTM資料」（https://data.gov.tw/dataset/176927），
選「不分幅_台灣20MDEM(2025)」（約 270 MB 的 zip，裡面是 DEM_tawiwan_V2025.tif + .tfw），解壓到 tools/dem/raw/。
授權：政府資料開放授權條款－第 1 版，使用時需標示來源「內政部」。

做法：
- 每 500×500 格（10 km × 10 km）一塊，整塊都是海（無資料）的不輸出，全台約 430 塊。
- 高度四捨五入到 1 m、存 int16（實測對跑步熱量影響 < 0.3%），沿著每一列做差分再壓縮，全部約 60 MB。
- 輸出 backend/data/taiwan_dem/index.json 與 r{列}_c{行}.npz，讀取方式見 backend/app/services/elevation.py 的 TiledDem。

用法（在 repo 根目錄，需要 tifffile：backend\\.venv\\Scripts\\pip install tifffile）：
  backend\\.venv\\Scripts\\python tools\\dem\\build_taiwan_dem.py tools\\dem\\raw\\taiwan_2025\\DEM_tawiwan_V2025.tif
"""
from __future__ import annotations

import argparse
import json
import shutil
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "backend"))

from app.services.elevation import TILE_NODATA, TiledDem, encode_tile  # noqa: E402

TILE = 500
NODATA_BELOW = -1000.0  # 原始檔以 -32767 表示海面／無資料


def read_world_file(tif: Path) -> tuple[float, float, float]:
    """.tfw：第 1 行格距，第 5、6 行是左上角那一格「中心點」的 TWD97 座標。"""
    lines = [float(v) for v in tif.with_suffix(".tfw").read_text().split()]
    cell, x0, y0 = lines[0], lines[4], lines[5]
    if abs(lines[3] + cell) > 1e-9:
        sys.exit(".tfw 的 y 格距不是 -x 格距，不是預期的北上網格")
    return x0, y0, cell


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("tif", type=Path, help="DEM_tawiwan_V2025.tif（同一資料夾要有 .tfw）")
    parser.add_argument("--out", type=Path, default=ROOT / "backend" / "data" / "taiwan_dem")
    args = parser.parse_args()
    try:
        import tifffile
    except ImportError:
        sys.exit("需要 tifffile：backend\\.venv\\Scripts\\pip install tifffile")

    x0, y0, cell = read_world_file(args.tif)
    grid = tifffile.memmap(args.tif)  # 約 750 MB，用 memmap 一塊一塊讀
    rows, cols = grid.shape
    if args.out.exists():
        shutil.rmtree(args.out)
    args.out.mkdir(parents=True)

    tiles, total = [], 0
    for r in range(0, rows, TILE):
        for c in range(0, cols, TILE):
            block = np.asarray(grid[r : r + TILE, c : c + TILE], dtype=np.float64)
            valid = block > NODATA_BELOW
            if not valid.any():
                continue
            meters = np.where(valid, np.rint(block), TILE_NODATA).astype(np.int16)
            path = args.out / f"r{r // TILE}_c{c // TILE}.npz"
            np.savez_compressed(path, d=encode_tile(meters))
            tiles.append([r // TILE, c // TILE])
            total += path.stat().st_size
    index = {
        "source": "內政部 2025年版全臺灣20公尺網格數值地形模型DTM（政府資料開放授權條款－第1版）",
        "crs": "TWD97 TM2 (EPSG:3826)",
        "x0": x0, "y0": y0, "cell": cell, "tile": TILE, "rows": rows, "cols": cols,
        "nodata": TILE_NODATA, "tiles": tiles,
    }
    (args.out / "index.json").write_text(json.dumps(index, ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"{len(tiles)} 塊，共 {total / 1e6:.1f} MB → {args.out}")

    # 抽查：每塊隨機取幾格，確認讀回來和原始檔一致（誤差只來自四捨五入到 1 m）
    dem = TiledDem(args.out)
    rng = np.random.default_rng(0)
    worst = 0.0
    for tr, tc in tiles[:: max(1, len(tiles) // 60)]:
        for _ in range(20):
            rr = tr * TILE + int(rng.integers(0, TILE))
            cc = tc * TILE + int(rng.integers(0, TILE))
            if rr >= rows or cc >= cols or grid[rr, cc] <= NODATA_BELOW:
                continue
            worst = max(worst, abs(dem.cell_value(rr, cc) - float(grid[rr, cc])))
    print(f"抽查最大誤差 {worst:.2f} m（應 ≤ 0.5）")


if __name__ == "__main__":
    main()
