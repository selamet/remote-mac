# Window layout of the disk image, read by dmgbuild (scripts/make-dmg.sh runs it).
# Positions are icon centres and must match the picture in background.html.
import os

stage = defines["stage"]
here = defines["here"]

format = "UDZO"
filesystem = "HFS+"
files = [os.path.join(stage, "Remote Mac Sunucusu.app"), os.path.join(stage, "Remote Mac.app")]
symlinks = {"Applications": "/Applications"}
background = os.path.join(here, "background.tiff")

# The height includes the title bar.
window_rect = ((200, 160), (720, 532))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
show_icon_preview = False
arrange_by = None
icon_size = 88
text_size = 12
label_pos = "bottom"
icon_locations = {
    "Remote Mac Sunucusu.app": (312, 176),
    "Remote Mac.app": (312, 328),
    "Applications": (590, 250),
    # Seen only by people who show hidden files: kept out of the picture, below the window.
    ".background.tiff": (360, 900),
    ".DS_Store": (480, 900),
    ".fseventsd": (240, 900),
}
