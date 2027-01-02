import sys
from pathlib import Path

import photos

names = {
    "station": "St_Pancras_railway_station,_London,_England,_GB,_IMG_4934_edit.jpg",
    "road": "Autumn_road_(31590875432).jpg",
    "stream": "Stream_in_the_forest_(30538135020).jpg",
}
if __name__ == "__main__":
    photos.SOURCES = names
    photos.fetch(Path(sys.argv[1]) / "gallery")
