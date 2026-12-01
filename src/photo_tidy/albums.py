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


def _is_permission_error(e) -> bool:
    return "-1743" in str(e) or "Not authorised" in str(e) or "Not authorized" in str(e)


def album_size(album_name: str) -> int:
    """Number of items in an album (0 if it doesn't exist)."""
    import photoscript

    try:
        album = photoscript.PhotosLibrary().album(album_name)
        return len(album.photos()) if album else 0
    except Exception as e:
        if _is_permission_error(e):
            raise SystemExit(AUTOMATION_HELP) from None
        raise


def remove_album(album_name: str) -> bool:
    """Remove an album. The photos in it stay in the library. Returns False if it couldn't."""
    import photoscript

    try:
        lib = photoscript.PhotosLibrary()
        album = lib.album(album_name)
        if album:
            lib.delete_album(album)
        return True
    except Exception as e:
        if _is_permission_error(e):
            raise SystemExit(AUTOMATION_HELP) from None
        return False
