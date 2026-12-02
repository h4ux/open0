# SPDX-License-Identifier: Apache-2.0
# dmgbuild settings. Run through scripts/make-dmg.sh.
app = defines["app"]
format = "UDZO"
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}
background = defines["background"]
window_rect = ((200, 180), (660, 448))      # 420 of content, plus the title bar
default_view = "icon-view"
show_toolbar = show_sidebar = show_status_bar = show_pathbar = show_tab_view = False
icon_size = 128
text_size = 14
icon_locations = {"Porthole.app": (160, 205), "Applications": (500, 205)}
