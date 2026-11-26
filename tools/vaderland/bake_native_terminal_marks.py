"""Bake the terminal branding from the Road terminal.js Canvas recipe."""

import argparse
import base64
from pathlib import Path

from playwright.sync_api import sync_playwright


PAINT = """(isBand) => {
    const canvas = document.createElement('canvas');
    canvas.width = 1536;
    canvas.height = isBand ? 176 : 1536;
    const ctx = canvas.getContext('2d');
    ctx.fillStyle = '#ffcc76';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    if (isBand) {
        ctx.font = '600 108px system-ui';
        ctx.fillText('V A D E R L A N D     /     V T X', 768, 88, 1450);
    } else {
        for (const side of [-1, 1]) {
            ctx.save();
            ctx.translate(768, 488);
            ctx.scale(side, 1);
            ctx.beginPath();
            ctx.moveTo(0, 48); ctx.lineTo(270, -121); ctx.lineTo(128, -102); ctx.lineTo(0, -7);
            ctx.fill();
            ctx.beginPath();
            ctx.moveTo(18, -52); ctx.lineTo(123, -128); ctx.lineTo(74, -117); ctx.lineTo(20, -79);
            ctx.fill();
            ctx.restore();
        }
        ctx.font = '600 113px system-ui';
        ctx.fillText('V A D E R L A N D', 768, 715, 1190);
        ctx.font = 'bold 199px system-ui';
        ctx.fillText('VTX', 768, 905, 725);
    }
    return canvas.toDataURL('image/png').split(',')[1];
}"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("chromium", type=Path)
    parser.add_argument("output_directory", type=Path)
    args = parser.parse_args()
    args.output_directory.mkdir(parents=True, exist_ok=True)
    with sync_playwright() as playwright:
        with playwright.chromium.launch(executable_path=args.chromium, headless=True) as browser:
            page = browser.new_page()
            for is_band, name in [(False, "terminal-roof-mark.png"), (True, "terminal-band-mark.png")]:
                texture = base64.b64decode(page.evaluate(PAINT, is_band))
                (args.output_directory / name).write_bytes(texture)


if __name__ == "__main__":
    main()
