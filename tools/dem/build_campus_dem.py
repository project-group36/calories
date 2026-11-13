"""把內政部 20m 數值地形模型（DTM）裁成清大＋交大範圍，存成後端用的小檔案。

下載：政府資料開放平臺搜尋「20公尺網格數值地形模型」，選最新年版。
支援兩種格式：
  - GeoTIFF（.tif）：需要額外安裝 rasterio（pip install rasterio）
  - 文字格點（.grd / .xyz / .csv / .txt）：每行「X Y Z」或「X,Y,Z」，TWD97 TM2 座標
  - 資料夾：「分幅」下載解壓後的多個 .grd 圖幅，會合併成一張

用法（在 repo 根目錄）：
  backend\\.venv\\Scripts\\python tools\\dem\\build_campus_dem.py 下載的檔案.tif
  backend\\.venv\\Scripts\\python tools\\dem\\build_campus_dem.py 下載的檔案.tif --check
輸出：backend/data/campus_dem.npz
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "backend"))

from app.services.elevation import DemGrid  # noqa: E402
from app.services.geo import wgs84_to_twd97  # noqa: E402

# 清大＋交大光復校區＋周邊（含 300 m 緩衝）
CAMPUS_BBOX_LATLNG = {"south": 24.7720, "north": 24.8050, "west": 120.9820, "east": 121.0080}
MARGIN_M = 300

# 用來檢查結果是否合理的地點（高度只是大概，請以實測或 Google 地圖等高線比對）
LANDMARKS = {
    "清大 成功湖": (24.7935, 120.9945),
    "清大 南校區": (24.7880, 120.9905),
    "清大 大門": (24.7960, 120.9965),
    "交大 浩然圖書館": (24.7869, 121.0000),
    "交大 竹湖": (24.7895, 120.9975),
}


def bbox_twd97(margin: float = MARGIN_M) -> tuple[float, float, float, float]:
    b = CAMPUS_BBOX_LATLNG
    corners = [wgs84_to_twd97(lat, lng) for lat in (b["south"], b["north"]) for lng in (b["west"], b["east"])]
    xs, ys = [c[0] for c in corners], [c[1] for c in corners]
    return min(xs) - margin, min(ys) - margin, max(xs) + margin, max(ys) + margin


def read_geotiff(path: Path, bbox: tuple[float, float, float, float]) -> DemGrid:
    try:
        import rasterio
        from rasterio.windows import from_bounds
    except ImportError:
        sys.exit("讀 GeoTIFF 需要 rasterio：backend\\.venv\\Scripts\\pip install rasterio")
    with rasterio.open(path) as src:
        if src.crs and src.crs.to_epsg() not in (3826, None):
            sys.exit(f"座標系統是 EPSG:{src.crs.to_epsg()}，預期 TWD97 TM2（EPSG:3826）")
        window = from_bounds(*bbox, transform=src.transform).round_offsets().round_lengths()
        heights = src.read(1, window=window).astype(np.float64)
        if src.nodata is not None:
            heights[heights == src.nodata] = np.nan
        t = src.window_transform(window)
        cell = t.a
        return DemGrid(heights, x0=t.c + cell / 2, y0=t.f - cell / 2, cell=cell)


XYZ_SUFFIXES = {".grd", ".xyz", ".csv", ".txt"}


def xyz_files(source: Path) -> list[Path]:
    """單一檔案，或資料夾（例如內政部「分幅」下載解壓後的一堆 .grd 圖幅）。"""
    if source.is_dir():
        files = sorted(p for p in source.rglob("*") if p.suffix.lower() in XYZ_SUFFIXES and p.name != "manifest.csv")
        if not files:
            sys.exit(f"{source} 裡沒有 .grd／.xyz 檔")
        return files
    return [source]


def read_xyz(source: Path | list[Path], bbox: tuple[float, float, float, float]) -> DemGrid:
    xmin, ymin, xmax, ymax = bbox
    xs, ys, zs = [], [], []
    for path in source if isinstance(source, list) else xyz_files(source):
        with path.open(encoding="utf-8", errors="ignore") as f:
            for line in f:
                parts = line.replace(",", " ").split()
                if len(parts) < 3:
                    continue
                try:
                    x, y, z = float(parts[0]), float(parts[1]), float(parts[2])
                except ValueError:
                    continue  # 標題列
                if xmin <= x <= xmax and ymin <= y <= ymax:
                    xs.append(x)
                    ys.append(y)
                    zs.append(z)
    if not xs:
        sys.exit("檔案中沒有落在校園範圍內的點，請確認是 TWD97 TM2 座標的全台檔案")
    ux, uy = np.unique(xs), np.unique(ys)[::-1]  # y 由北到南
    cell = float(np.median(np.diff(ux)))
    grid = np.full((len(uy), len(ux)), np.nan)
    col = np.rint((np.array(xs) - ux[0]) / cell).astype(int)
    row = np.rint((uy[0] - np.array(ys)) / cell).astype(int)
    grid[row, col] = zs
    return DemGrid(grid, x0=float(ux[0]), y0=float(uy[0]), cell=cell)


def report(grid: DemGrid) -> None:
    valid = grid.h[~np.isnan(grid.h)]
    print(f"網格 {grid.rows} × {grid.cols}，格距 {grid.cell:g} m，"
          f"高度 {valid.min():.1f} ～ {valid.max():.1f} m，無資料 {np.isnan(grid.h).sum()} 格")
    for name, (lat, lng) in LANDMARKS.items():
        h = grid.lookup([(lat, lng)])[0]
        print(f"  {name:<12} {'—' if h is None else f'{h:6.1f} m'}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("source", type=Path, help="下載的 DTM 檔（.tif 或文字格點），或放分幅 .grd 檔的資料夾")
    parser.add_argument("--out", type=Path, default=ROOT / "backend" / "data" / "campus_dem.npz")
    parser.add_argument("--check", action="store_true", help="只顯示結果，不寫檔")
    args = parser.parse_args()

    bbox = bbox_twd97()
    reader = read_geotiff if args.source.suffix.lower() in {".tif", ".tiff"} else read_xyz
    grid = reader(args.source, bbox)
    report(grid)
    if not args.check:
        args.out.parent.mkdir(parents=True, exist_ok=True)
        np.savez_compressed(args.out, heights=grid.h, x0=grid.x0, y0=grid.y0, cell=grid.cell)
        print(f"已寫入 {args.out}（{args.out.stat().st_size / 1024:.0f} KB）")


if __name__ == "__main__":
    main()
