"""Add photos to albums in Photos.app (via AppleScript, using photoscript). Never deletes."""
from __future__ import annotations


def add_to_album(album_name: str, uuids: list[str], batch: int = 100) -> int:
    import photoscript

    if not uuids:
        return 0
    lib = photoscript.PhotosLibrary()
    album = lib.album(album_name) or lib.create_album(album_name)
    for i in range(0, len(uuids), batch):
        album.add([photoscript.Photo(u) for u in uuids[i:i + batch]])
    return len(uuids)
