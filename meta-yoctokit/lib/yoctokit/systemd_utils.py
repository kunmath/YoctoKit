"""systemd unit-name escaping and template rendering for YoctoKit recipes.

Pure Python so it is usable from BitBake (via addpylib) and from tests.
"""

from __future__ import annotations

_LITERAL = frozenset(
    b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789:_"
)


def escape(value: str) -> str:
    """Escape a string like `systemd-escape` (UTF-8 bytes, ASCII-only literals)."""
    out = []
    for i, byte in enumerate(value.encode("utf-8")):
        if byte in _LITERAL or (byte == ord(".") and i > 0):
            out.append(chr(byte))
        elif byte == ord("/"):
            out.append("-")
        else:
            out.append("\\x%02x" % byte)
    return "".join(out)


def escape_path(path: str) -> str:
    """Escape a filesystem path like `systemd-escape --path`."""
    parts = [p for p in path.split("/") if p]
    if not parts:
        return "-"
    return escape("/".join(parts))


def mount_unit_name(path: str) -> str:
    return escape_path(path) + ".mount"


def label_device_dropin_dir(label: str) -> str:
    """Drop-in directory for the /dev/disk/by-label/<label> device unit."""
    return escape_path("/dev/disk/by-label/" + label) + ".device.d"


def render_template(text: str, substitutions: dict[str, str]) -> str:
    """Replace @KEY@ placeholders literally (no regex or backslash handling)."""
    for key, value in substitutions.items():
        text = text.replace("@%s@" % key, value)
    return text


def render_data_mount_units(
    templates: dict[str, str],
    data_mount: str,
    data_label: str,
    libexecdir: str,
    rauc: bool,
) -> dict[str, str]:
    """Render yoctokit-data-mount units.

    `templates` maps source file names to their contents. Returns a mapping
    of paths relative to the systemd system unit directory to file contents.
    """
    unit = mount_unit_name(data_mount)
    subs = {
        "DATA_LABEL": data_label,
        "DATA_MOUNT": data_mount,
        "MOUNT_UNIT": unit,
        "LIBEXECDIR": libexecdir,
        # RAUC keeps its status on the data partition, so the mount is mandatory.
        "MOUNT_OPTIONS": "Options=defaults" if rauc else "Options=nofail",
    }
    files = {
        unit: render_template(templates["data.mount.in"], subs),
        "yoctokit-data-init.service": render_template(
            templates["yoctokit-data-init.service.in"], subs
        ),
        "sshdgenkeys.service.d/10-yoctokit-data.conf": templates[
            "10-sshdgenkeys-data.conf"
        ],
    }
    if rauc:
        files["rauc.service.d/10-yoctokit-data.conf"] = render_template(
            templates["10-rauc-data.conf.in"], subs
        )
    else:
        files[label_device_dropin_dir(data_label) + "/10-yoctokit-timeout.conf"] = (
            templates["10-yoctokit-timeout.conf"]
        )
    return files
