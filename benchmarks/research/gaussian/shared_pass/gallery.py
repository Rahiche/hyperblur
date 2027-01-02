import sys
from pathlib import Path

import photos

names = {
    "kingfisher": "Common_Kingfisher_(Alcedo_atthis)_-_2.jpg",
    "london": "City_of_London,_seen_from_Tower_Bridge.jpg",
    "nebula": "Pillars_of_creation_2014_HST_WFC3-UVIS_full-res.jpg",
}
if __name__ == "__main__":
    photos.SOURCES = names
    photos.fetch(Path(sys.argv[1]) / "gallery")
