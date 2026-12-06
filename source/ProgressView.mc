import Toybox.Attention;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

// Shows a running operation and its outcome.
class ProgressView extends WatchUi.View {

    enum State {
        STATE_RUNNING,
        STATE_SUCCESS,
        STATE_FAILED
    }

    private var _carLabel as String;
    private var _state as State = STATE_RUNNING;
    private var _title as String = "";
    private var _detail as String or Null;

    function initialize(carLabel as String) {
        View.initialize();
        _carLabel = carLabel;
    }

    function isRunning() as Boolean {
        return _state == STATE_RUNNING;
    }

    function onStatus(text as String) as Void {
        _title = text;
        WatchUi.requestUpdate();
    }

    function onFinished(success as Boolean, title as String, detail as String or Null) as Void {
        _state = success ? STATE_SUCCESS : STATE_FAILED;
        _title = title;
        _detail = detail;
        if (Attention has :vibrate) {
            Attention.vibrate(success
                ? [new Attention.VibeProfile(60, 150)]
                : [new Attention.VibeProfile(80, 150), new Attention.VibeProfile(0, 100), new Attention.VibeProfile(80, 150)]);
        }
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        Ui.clear(dc);
        var y = Ui.contentTop(dc);
        y = Ui.text(dc, _carLabel, Graphics.FONT_XTINY, y);
        var marker = _state == STATE_RUNNING ? "..." : (_state == STATE_SUCCESS ? "OK" : "FAILED");
        y = Ui.text(dc, marker, Graphics.FONT_SMALL, y + 4);
        y = Ui.text(dc, _title, Graphics.FONT_SMALL, y + 2);
        if (_detail != null) {
            Ui.text(dc, _detail as String, Graphics.FONT_XTINY, y + 4);
        }
    }
}

class ProgressDelegate extends WatchUi.BehaviorDelegate {

    private var _view as ProgressView;

    function initialize(view as ProgressView) {
        BehaviorDelegate.initialize();
        _view = view;
    }

    function onBack() as Boolean {
        if (_view.isRunning()) {
            getApp().controller.cancel();
        }
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        return true;
    }

    function onSelect() as Boolean {
        if (!_view.isRunning()) {
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
        }
        return true;
    }
}
