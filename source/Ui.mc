import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

// Drawing helpers shared by the custom views. Instinct watches reserve a round
// "subscreen" in the top-right corner, so content starts below it, clear of its ring.
module Ui {

    // The subscreen's bezel ring reaches a few pixels below its bounds and clipped the first line.
    const SUBSCREEN_MARGIN = 8;

    function clear(dc as Graphics.Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
    }

    function contentTop(dc as Graphics.Dc) as Number {
        if (WatchUi has :getSubscreen) {
            var subscreen = WatchUi.getSubscreen();
            if (subscreen != null) {
                return subscreen.y + subscreen.height + SUBSCREEN_MARGIN;
            }
        }
        return dc.getHeight() / 6;
    }

    // Draws text centred horizontally, wrapped to the screen width. Returns the
    // y coordinate below the drawn block.
    function text(dc as Graphics.Dc, value as String, font as Graphics.FontType, y as Number) as Number {
        var width = dc.getWidth() * 4 / 5;
        var maxHeight = dc.getHeight() - y;
        if (maxHeight <= 0) {
            return y;
        }
        var wrapped = Graphics.fitTextToArea(value, font, width, maxHeight, true);
        if (wrapped == null) {
            return y;
        }
        dc.drawText(dc.getWidth() / 2, y, font, wrapped, Graphics.TEXT_JUSTIFY_CENTER);
        return y + dc.getTextDimensions(wrapped, font)[1];
    }
}
