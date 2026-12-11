"""Replay: dashboards MoreMenu -> kit ApActionMenu (run from frontend/)."""
import re, pathlib
base = pathlib.Path("apps/console/src/features/dashboards")
files = ["playlists/PlaylistsScreen.vue","library/LibraryScreen.vue","directory/RowActions.vue","viewer/ViewerActions.vue","editor/EditSectionHead.vue"]
for f in files:
    p = base / f; s = p.read_text()
    s = re.sub(r'import MoreMenu from "[^"]*MoreMenu\.vue";\n', '', s)
    s = s.replace("<MoreMenu", "<ApActionMenu")
    if "viewer/ViewerActions" in f:
        s = s.replace("<ApActionMenu\n      :items=\"menu\"", "<ApActionMenu\n      label=\"More dashboard actions\"\n      :items=\"menu\"")
    p.write_text(s)
    print(f, "needs ApActionMenu in @/ui import" , 'ApActionMenu' in s)
