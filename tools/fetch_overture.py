"""Descarcă datele Overture Maps (derivate din OpenStreetMap) pentru zona Munților Rodnei.

Utilizare: python fetch_overture.py <dosar_ieșire> <temă/tip> [...]
"""
import sys
import pathlib
import pyarrow.compute as pc
import pyarrow.dataset as ds
import pyarrow.fs as fs
import pyarrow.parquet as pq

RELEASE = "2026-12-16.0"
WEST, SOUTH, EAST, NORTH = 24.48, 47.40, 25.08, 47.70


def fetch(theme, kind, out):
    s3 = fs.S3FileSystem(anonymous=True, region="us-west-2")
    path = f"overturemaps-us-west-2/release/{RELEASE}/theme={theme}/type={kind}/"
    data = ds.dataset(path, filesystem=s3, format="parquet")
    box = (
        (pc.field("bbox", "xmin") < EAST)
        & (pc.field("bbox", "xmax") > WEST)
        & (pc.field("bbox", "ymin") < NORTH)
        & (pc.field("bbox", "ymax") > SOUTH)
    )
    table = data.to_table(filter=box)
    pq.write_table(table, out / f"{kind}.parquet")
    print(theme, kind, table.num_rows, flush=True)


if __name__ == "__main__":
    out = pathlib.Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    for item in sys.argv[2:]:
        fetch(*item.split("/"), out)
