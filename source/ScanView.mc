import Toybox.BluetoothLowEnergy;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

// Lists the strongest nearby Bluetooth devices: advertised name (or "?"), signal strength, "T"
// when it advertises like a Tesla and "=" when its name is the selected car's. For finding out
// why the car isn't found.
class ScanView extends WatchUi.View {

    const MAX_ROWS = 5;
    // Busy places advertise hundreds of devices; keep the strongest so memory stays bounded.
    const MAX_SEEN = 30;

    private var _seen as Array<Array> = [] as Array<Array>;
    private var _carName as String or Null;
    private var _scanning as Boolean = false;

    function initialize() {
        View.initialize();
        var car = Flows.selectedCar();
        _carName = car != null ? Tesla.localName(car["vin"] as String) : null;
    }

    function onShow() as Void {
        _scanning = getApp().link.observe(method(:onResult));
    }

    function onHide() as Void {
        getApp().link.stopObserving();
    }

    function onResult(scan as BluetoothLowEnergy.ScanResult) as Void {
        var link = getApp().link;
        var name = link.advertisedName(scan);
        var row = [scan, name, scan.getRssi(), link.isTeslaCandidate(scan)];
        for (var i = 0; i < _seen.size(); i++) {
            if ((_seen[i][0] as BluetoothLowEnergy.ScanResult).isSameDevice(scan)) {
                if (name == null) {
                    row[1] = _seen[i][1];
                }
                _seen[i] = row;
                WatchUi.requestUpdate();
                return;
            }
        }
        if (_seen.size() >= MAX_SEEN) {
            var weakest = 0;
            for (var i = 1; i < _seen.size(); i++) {
                if ((_seen[i][2] as Number) < (_seen[weakest][2] as Number)) {
                    weakest = i;
                }
            }
            if ((_seen[weakest][2] as Number) >= scan.getRssi()) {
                return;
            }
            _seen.remove(_seen[weakest]);
        }
        _seen.add(row);
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        Ui.clear(dc);
        var y = Ui.contentTop(dc);
        if (!_scanning) {
            Ui.text(dc, "Bluetooth busy, try again", Graphics.FONT_XTINY, y);
            return;
        }
        y = Ui.text(dc, _seen.size() + " devices", Graphics.FONT_XTINY, y);
        var shown = [] as Array<Number>;
        for (var n = 0; n < MAX_ROWS && n < _seen.size(); n++) {
            var best = -1;
            for (var i = 0; i < _seen.size(); i++) {
                if (shown.indexOf(i) < 0 && (best < 0 || (_seen[i][2] as Number) > (_seen[best][2] as Number))) {
                    best = i;
                }
            }
            shown.add(best);
            var row = _seen[best];
            var name = row[1] as String or Null;
            var label = name == null ? "?" : (name.length() > 12 ? name.substring(0, 12) as String : name);
            var flags = ((row[3] as Boolean) ? " T" : "") + (name != null && name.equals(_carName) ? " =" : "");
            dc.drawText(dc.getWidth() / 2, y, Graphics.FONT_XTINY, label + " " + row[2] + flags,
                Graphics.TEXT_JUSTIFY_CENTER);
            y += dc.getFontHeight(Graphics.FONT_XTINY);
        }
    }
}

class ScanDelegate extends WatchUi.BehaviorDelegate {
    function initialize() {
        BehaviorDelegate.initialize();
    }
}
