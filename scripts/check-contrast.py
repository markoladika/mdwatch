#!/usr/bin/env python3
"""REQ-1403 / DESIGN.md DM6 — contrast is verified, never assumed.

Parses the token blocks out of Resources/index.html and checks every text-on-surface
pair against WCAG AA in BOTH themes. Fails the build on a violation.

WCAG AA: 4.5:1 for body text, 3.0:1 for large text (>=18.66px bold or >=24px).
Body copy here is 16px, so 4.5 is the bar. Muted metadata is 11-12px — same bar.
"""
import re, sys, pathlib

AA_BODY = 4.5
AA_LARGE = 3.0

def srgb_to_linear(c):
    c = c / 255.0
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4

def luminance(hex_colour):
    h = hex_colour.lstrip('#')
    r, g, b = (int(h[i:i+2], 16) for i in (0, 2, 4))
    return 0.2126 * srgb_to_linear(r) + 0.7152 * srgb_to_linear(g) + 0.0722 * srgb_to_linear(b)

def ratio(fg, bg):
    a, b = luminance(fg), luminance(bg)
    lo, hi = min(a, b), max(a, b)
    return (hi + 0.05) / (lo + 0.05)

def tokens(css, selector):
    """Pull `--name: #hex;` pairs out of one block."""
    block = re.search(re.escape(selector) + r'\s*\{(.*?)\}', css, re.S)
    if not block:
        sys.exit(f"✗ token block not found: {selector}")
    return dict(re.findall(r'--([\w-]+):\s*(#[0-9A-Fa-f]{6})', block.group(1)))

# Every pair a user actually reads.
PAIRS = [
    ("text-primary", "surface",        AA_BODY,  "body on app background"),
    ("text-primary", "surface-raised", AA_BODY,  "body on document column"),
    ("text-primary", "surface-sunken", AA_BODY,  "body on sidebar/code block"),
    ("text-muted",   "surface",        AA_BODY,  "metadata on background"),
    ("text-muted",   "surface-sunken", AA_BODY,  "metadata on sidebar"),
    ("accent-deep",  "surface",        AA_BODY,  "links on background"),
    ("accent-deep",  "surface-raised", AA_BODY,  "links on document"),
    ("accent-deep",  "surface-sunken", AA_LARGE, "accent on sidebar chrome"),
]

def main():
    css = pathlib.Path("Resources/index.html").read_text()
    themes = {"light": tokens(css, ":root"), "dark": tokens(css, '[data-theme="dark"]')}
    # Dark inherits anything it does not override.
    themes["dark"] = {**themes["light"], **themes["dark"]}

    failures = []
    print(f"{'theme':6} {'pair':38} {'ratio':>6}  min")
    print("-" * 62)
    for theme, t in themes.items():
        for fg, bg, minimum, label in PAIRS:
            if fg not in t or bg not in t:
                continue
            r = ratio(t[fg], t[bg])
            ok = r >= minimum
            print(f"{theme:6} {label:38} {r:6.2f}  {minimum}  {'✓' if ok else '✗ FAIL'}")
            if not ok:
                failures.append((theme, label, t[fg], t[bg], round(r, 2), minimum))

    print()
    if failures:
        print("✗ WCAG AA failures:")
        for theme, label, fg, bg, r, minimum in failures:
            print(f"   {theme}: {label} — {fg} on {bg} = {r}:1, needs {minimum}:1")
        sys.exit(1)
    print("✓ All text/surface pairs meet WCAG AA in both themes (DM6, REQ-1403).")

if __name__ == "__main__":
    main()
