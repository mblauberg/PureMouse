"""Materials and light for the device drawings: one look for every family, in vector only.

The mice are lit from above and a little to the front-left, as Apple draws hardware in System
Settings: a domed shell (a soft highlight high on the palm, the edges falling into shade), a rim of
light along the upper edge, a soft ground shadow, metal wheels sunk in dark slots and raised keys.
Everything is gradients, opacity and clipping, which `rsvg-convert` keeps as vectors in the PDF;
filters (blur) would be rasterised, so there are none. The light look is a pale grey mouse, the dark
look a graphite one.

Pure Python, no dependencies."""
from geo4 import f, pt, rrect, bbox, flatten

PALETTE = {
    "light": dict(
        # ground
        shadow="#000000", shadow_o=0.26, contact_o=0.20,
        # shell: palm (top to bottom), the front buttons, the flank and the thumb rest
        palm_hi="#EEEFF2", palm_lo="#B3B7BE", buttons_hi="#FBFBFC", buttons_lo="#DCDEE2",
        side_hi="#D3D6DA", side_lo="#A9ADB4", rest_hi="#C6C9CF", rest_lo="#A8ACB3",
        edge="#7F838B", edge_o=0.7, rim="#FFFFFF", rim_o=0.95, vignette="#4C5058", vignette_o=0.42,
        dome="#FFFFFF", dome_o=0.65,
        # lines: a dark groove with a light lip below it
        seam="#8B8F96", seam_o=0.85, lip="#FFFFFF", lip_o=0.85,
        # wheels and their slots
        slot_hi="#4A4D54", slot_lo="#7A7E86", metal_hi="#F7F8FA", metal_mid="#C9CCD2", metal_lo="#868A92",
        knurl="#6F737B", knurl_o=0.55, knurl_lit="#FFFFFF", knurl_lit_o=0.55,
        # keys
        key_hi="#FBFBFC", key_lo="#D5D8DC", key_edge="#9A9DA4", key_edge_o=0.7, key_rim="#FFFFFF", key_rim_o=0.9,
    ),
    "dark": dict(
        shadow="#000000", shadow_o=0.55, contact_o=0.45,
        palm_hi="#5E6167", palm_lo="#2C2E32", buttons_hi="#6A6D73", buttons_lo="#46494E",
        side_hi="#46494E", side_lo="#2C2E32", rest_hi="#4E5156", rest_lo="#36383D",
        edge="#0E0F10", edge_o=0.85, rim="#FFFFFF", rim_o=0.38, vignette="#0B0C0D", vignette_o=0.45,
        dome="#FFFFFF", dome_o=0.16,
        seam="#18191C", seam_o=0.9, lip="#FFFFFF", lip_o=0.14,
        slot_hi="#0D0E10", slot_lo="#232529", metal_hi="#E9EBEF", metal_mid="#AEB2B9", metal_lo="#61656D",
        knurl="#4D5158", knurl_o=0.7, knurl_lit="#FFFFFF", knurl_lit_o=0.35,
        key_hi="#7A7D83", key_lo="#55585E", key_edge="#141517", key_edge_o=0.7, key_rim="#FFFFFF", key_rim_o=0.25,
    ),
}


def defs(c):
    """The gradients every drawing uses, by id."""
    def linear(gid, stops, x1=0, y1=0, x2=0, y2=1, units=""):
        u = f' gradientUnits="{units}"' if units else ""
        s = "".join(f'<stop offset="{o}" stop-color="{col}"' + ("" if op is None else f' stop-opacity="{op}"') + "/>"
                    for o, col, op in stops)
        return f'<linearGradient id="{gid}" x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}"{u}>{s}</linearGradient>'

    def radial(gid, stops, cx=0.5, cy=0.5, r=0.5, fx=None, fy=None):
        fxy = f' fx="{fx}" fy="{fy}"' if fx is not None else ""
        s = "".join(f'<stop offset="{o}" stop-color="{col}" stop-opacity="{op}"/>' for o, col, op in stops)
        return f'<radialGradient id="{gid}" cx="{cx}" cy="{cy}" r="{r}"{fxy}>{s}</radialGradient>'

    return "".join([
        linear("palm", [(0, c["palm_hi"], None), (1, c["palm_lo"], None)]),
        linear("buttons", [(0, c["buttons_hi"], None), (1, c["buttons_lo"], None)]),
        linear("side", [(0, c["side_hi"], None), (1, c["side_lo"], None)], x1=1, y1=0, x2=0, y2=0.6),
        linear("rest", [(0, c["rest_hi"], None), (1, c["rest_lo"], None)]),
        # light from the upper left, falling off by the middle of the body
        linear("rim", [(0, c["rim"], c["rim_o"]), (0.45, c["rim"], 0)], x1=0.15, y1=0, x2=0.75, y2=0.7),
        radial("dome", [(0, c["dome"], c["dome_o"]), (1, c["dome"], 0)], cx=0.47, cy=0.36, r=0.42),
        radial("vignette", [(0, c["vignette"], 0), (0.72, c["vignette"], 0), (1, c["vignette"], c["vignette_o"])],
               cx=0.5, cy=0.48, r=0.62),
                # across a wheel: shade at both edges, a bright band just left of centre
        linear("metal", [(0, c["metal_lo"], None), (0.3, c["metal_hi"], None), (0.55, c["metal_mid"], None),
                         (1, c["metal_lo"], None)], x1=0, y1=0, x2=1, y2=0),
        # down a slot: its far wall in shadow, the near one catching light
        linear("slot", [(0, c["slot_hi"], None), (1, c["slot_lo"], None)]),
        linear("key", [(0, c["key_hi"], None), (1, c["key_lo"], None)]),
    ])


def ground(c, body_d):
    """A soft shadow the mouse's own shape: copies of the outline, each a little lower and wider and
    fainter, so it spreads below and beside the mouse and never where there is no mouse; then a
    tighter one where it meets the desk."""
    x0, y0, x1, y1 = bbox(flatten(body_d))
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    out = []
    # the art is 124 points tall and the longest mouse ends at 121.5, so the shadow spreads sideways
    # more than down
    for i in range(1, 7):
        kx, ky = 1 + i * 0.008, 1 + i * 0.0015
        out.append(f'<path d="{body_d}" transform="translate({f(cx)} {f(cy + i * 0.3)}) scale({kx:.4f} {ky:.4f}) '
                   f'translate({f(-cx)} {f(-cy)})" fill="{c["shadow"]}" fill-opacity="{c["shadow_o"] * 0.2:.3f}"/>')
    out.append(f'<path d="{body_d}" transform="translate(0 0.8)" fill="{c["shadow"]}" fill-opacity="{c["contact_o"]}"/>')
    return out


def shell(c, body_d):
    """The shell's light, laid over its fills inside the body clip: the dome highlight, the shaded
    edges and the rim of light along the upper edge, then the outline."""
    return [f'<path d="{body_d}" fill="url(#dome)"/>',
            f'<path d="{body_d}" fill="url(#vignette)"/>',
            f'<path d="{body_d}" fill="none" stroke="url(#rim)" stroke-width="1.6"/>']


def outline(c, body_d):
    return f'<path d="{body_d}" fill="none" stroke="{c["edge"]}" stroke-opacity="{c["edge_o"]}" stroke-width="0.45"/>'


def groove(c, d, width=0.45):
    """A seam: a dark line with a light lip just below it, so it reads as cut into the shell."""
    return [f'<path d="{d}" fill="none" stroke-linecap="round" stroke-linejoin="round" stroke="{c["lip"]}" '
            f'stroke-opacity="{c["lip_o"]}" stroke-width="{width}" transform="translate(0 0.45)"/>',
            f'<path d="{d}" fill="none" stroke-linecap="round" stroke-linejoin="round" stroke="{c["seam"]}" '
            f'stroke-opacity="{c["seam_o"]}" stroke-width="{width}"/>']


def roller_shape(cx, cy, length, width):
    return rrect(cx - width / 2, cy - length / 2, width, length, width / 2.4)


def roller(c, cx, cy, length, width, slot_len, slot_wid, part_id, pitch=1.1):
    """A metal wheel in its slot, seen from above: a recessed slot with a lit near edge, the wheel
    as a cylinder (shaded at its sides), fine knurling that fades towards the ends, and a sheen."""
    slot = rrect(cx - slot_wid / 2, cy - slot_len / 2, slot_wid, slot_len, min(slot_wid / 2, 3.5))
    wheel = roller_shape(cx, cy, length, width)
    out = [f'<path d="{slot}" fill="url(#slot)"/>',
           # the slot's near lip catches the light
           f'<path d="{slot}" fill="none" stroke="{c["lip"]}" stroke-opacity="{c["lip_o"]}" stroke-width="0.4" '
           f'transform="translate(0 0.35)"/>',
           f'<path d="{slot}" fill="none" stroke="{c["seam"]}" stroke-opacity="{c["seam_o"]}" stroke-width="0.35"/>',
           f'<path id="{part_id}" d="{wheel}" fill="url(#metal)"/>']
    n = int((length - 1.5) / pitch)
    y0 = cy - (n - 1) * pitch / 2
    dark = lit = ""
    for i in range(n):
        y = y0 + i * pitch
        # the cylinder curves away at its ends, so the ridges there are shorter
        t = abs(y - cy) / (length / 2)
        inset_x = 0.35 + 0.9 * t * t
        a, b = cx - width / 2 + inset_x, cx + width / 2 - inset_x
        dark += f"M{pt((a, y))}H{f(b)}"
        lit += f"M{pt((a, y + 0.3))}H{f(b)}"
    out.append(f'<path d="{lit}" fill="none" stroke="{c["knurl_lit"]}" stroke-opacity="{c["knurl_lit_o"]}" stroke-width="0.22"/>')
    out.append(f'<path d="{dark}" fill="none" stroke="{c["knurl"]}" stroke-opacity="{c["knurl_o"]}" stroke-width="0.3"/>')
    out.append(f'<path d="{wheel}" fill="none" stroke="{c["seam"]}" stroke-opacity="{c["seam_o"] * 0.8}" stroke-width="0.3"/>')
    return out


def key(c, d, part_id):
    """A raised key: a soft shadow below it, a light-to-shade fill, an edge and a lit upper rim."""
    clip = f"clip-{part_id}"
    return [f'<clipPath id="{clip}"><path d="{d}"/></clipPath>',
            f'<path d="{d}" transform="translate(0 0.5)" fill="{c["shadow"]}" fill-opacity="{c["contact_o"] * 0.9}"/>',
            f'<path id="{part_id}" d="{d}" fill="url(#key)"/>',
            # the rim: the outline moved down a little and kept inside the key, so only its upper edge shows
            f'<g clip-path="url(#{clip})"><path d="{d}" fill="none" stroke="{c["key_rim"]}" '
            f'stroke-opacity="{c["key_rim_o"]}" stroke-width="0.9" transform="translate(0 0.45)"/></g>',
            f'<path d="{d}" fill="none" stroke="{c["key_edge"]}" stroke-opacity="{c["key_edge_o"]}" stroke-width="0.35"/>']
