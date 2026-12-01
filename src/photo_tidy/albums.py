"""Add photos to albums in Photos.app (via AppleScript, using photoscript). Never deletes."""
from __future__ import annotations

AUTOMATION_HELP = (
    "macOS blocked controlling Photos (error -1743).\n"
    "Grant the app you're running this from permission to control Photos — run these two\n"
    "lines in the same terminal and click OK when macOS asks:\n"
    '    tccutil reset AppleEvents "$__CFBundleIdentifier"\n'
    "    osascript -e 'tell application \"Photos\" to count albums'\n"
    "(or System Settings → Privacy & Security → Automation → your terminal app → Photos),\n"
    "then run the command again."
)


def add_to_album(album_name: str, uuids: list[str], batch: int = 10000) -> int:
    # Photos asks for confirmation once per AppleScript call, so add in one big batch.
    import photoscript

    if not uuids:
        return 0
    try:
        lib = photoscript.PhotosLibrary()
        album = lib.album(album_name) or lib.create_album(album_name)
        for i in range(0, len(uuids), batch):
            album.add([photoscript.Photo(u) for u in uuids[i:i + batch]])
    except Exception as e:
        if "-1743" in str(e) or "Not authorised" in str(e) or "Not authorized" in str(e):
            raise SystemExit(AUTOMATION_HELP) from None
        raise
    return len(uuids)
