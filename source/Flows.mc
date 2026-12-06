import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

// Navigation between screens: actions menu, car management and pairing.
module Flows {

    function selectedCar() as Dictionary or Null {
        var app = getApp();
        if (KeyStore.getCar(app.selectedCar) == null) {
            app.selectedCar = KeyStore.defaultCar();
        }
        return KeyStore.getCar(app.selectedCar);
    }

    function runOperation(op as KeyController.Operation) as Void {
        pushOperation(op, getApp().selectedCar, false);
    }

    // Shows a ProgressView and starts the operation. With replace, the view
    // replaces the current one (used from confirmation and intro screens).
    function pushOperation(op as KeyController.Operation, carIndex as Number, replace as Boolean) as Void {
        var car = KeyStore.getCar(carIndex);
        if (car == null) {
            return;
        }
        var view = new ProgressView(KeyStore.carLabel(car));
        if (replace) {
            WatchUi.switchToView(view, new ProgressDelegate(view), WatchUi.SLIDE_LEFT);
        } else {
            WatchUi.pushView(view, new ProgressDelegate(view), WatchUi.SLIDE_LEFT);
        }
        getApp().controller.start(op, carIndex, view);
    }

    function confirmOperation(prompt as String, op as KeyController.Operation) as Void {
        var view = new ConfirmView(prompt);
        WatchUi.pushView(view, new ConfirmOperationDelegate(op), WatchUi.SLIDE_LEFT);
    }

    function showActions() as Void {
        var menu = new ActionsMenu();
        WatchUi.pushView(menu, new ActionsMenuDelegate(), WatchUi.SLIDE_LEFT);
    }

    function showSwitchCar() as Void {
        var menu = new WatchUi.Menu2({:title => "Switch car"});
        var cars = KeyStore.cars();
        for (var i = 0; i < cars.size(); i++) {
            menu.addItem(new WatchUi.MenuItem(KeyStore.carLabel(cars[i]), i == KeyStore.defaultCar() ? "Default" : null, i, null));
        }
        WatchUi.pushView(menu, new SwitchCarDelegate(), WatchUi.SLIDE_LEFT);
    }

    function showCars() as Void {
        WatchUi.pushView(new CarsMenu(), new CarsMenuDelegate(), WatchUi.SLIDE_LEFT);
    }

    function showCar(index as Number) as Void {
        var car = KeyStore.getCar(index);
        if (car == null) {
            return;
        }
        var menu = new WatchUi.Menu2({:title => KeyStore.carLabel(car)});
        menu.addItem(new WatchUi.MenuItem("Pair with car", null, :pair, null));
        menu.addItem(new WatchUi.MenuItem("Show VIN", null, :vin, null));
        menu.addItem(new WatchUi.MenuItem("Set as default", null, :setDefault, null));
        menu.addItem(new WatchUi.MenuItem("Remove", null, :remove, null));
        WatchUi.pushView(menu, new CarMenuDelegate(index), WatchUi.SLIDE_LEFT);
    }

    function startAddCar() as Void {
        if (!KeyStore.ensureWatchKey()) {
            var view = new ProgressView("Tesla Key");
            WatchUi.pushView(view, new ProgressDelegate(view), WatchUi.SLIDE_LEFT);
            view.onFinished(false, "Not supported", "This watch failed the crypto self-test");
            return;
        }
        var view = new VinEntryView();
        WatchUi.pushView(view, new VinEntryDelegate(view), WatchUi.SLIDE_LEFT);
    }

    function chooseRole(vin as String) as Void {
        var menu = new WatchUi.Menu2({:title => "Key role"});
        menu.addItem(new WatchUi.MenuItem("Driver", "Recommended", Tesla.ROLE_DRIVER, null));
        menu.addItem(new WatchUi.MenuItem("Owner", "Can manage keys", Tesla.ROLE_OWNER, null));
        WatchUi.switchToView(menu, new RoleMenuDelegate(vin), WatchUi.SLIDE_LEFT);
    }

    function chooseName(vin as String, role as Number) as Void {
        var menu = new WatchUi.Menu2({:title => "Car name"});
        var names = ["Model Y", "Model 3", "Model S", "Model X", "Cybertruck"];
        for (var i = 0; i < names.size(); i++) {
            menu.addItem(new WatchUi.MenuItem(names[i], null, names[i], null));
        }
        WatchUi.switchToView(menu, new NameMenuDelegate(vin, role), WatchUi.SLIDE_LEFT);
    }

    function showPairIntro(index as Number) as Void {
        WatchUi.switchToView(new PairIntroView(index), new PairIntroDelegate(index), WatchUi.SLIDE_LEFT);
    }
}

// Menu2 rebuilt every time it is shown, so it reflects cars added, paired or
// removed on screens pushed above it.
class RefreshingMenu extends WatchUi.Menu2 {

    private var _itemCount as Number = 0;

    function initialize(title as String) {
        Menu2.initialize({:title => title});
    }

    function onShow() as Void {
        refresh();
        Menu2.onShow();
    }

    function refresh() as Void {
        for (var i = _itemCount - 1; i >= 0; i--) {
            deleteItem(i);
        }
        _itemCount = 0;
        populate();
    }

    function add(item as WatchUi.MenuItem) as Void {
        addItem(item);
        _itemCount++;
    }

    function populate() as Void {
    }
}

class ActionsMenu extends RefreshingMenu {
    function initialize() {
        RefreshingMenu.initialize("Tesla Key");
        refresh();
    }

    function populate() as Void {
        if (Flows.selectedCar() != null) {
            add(new WatchUi.MenuItem("Lock", null, :lock, null));
            add(new WatchUi.MenuItem("Open trunk", null, :trunk, null));
            add(new WatchUi.MenuItem("Open frunk", null, :frunk, null));
            add(new WatchUi.MenuItem("Keyless drive", null, :drive, null));
            add(new WatchUi.MenuItem("Car status", null, :status, null));
            if (KeyStore.carCount() > 1) {
                add(new WatchUi.MenuItem("Switch car", null, :switchCar, null));
            }
        }
        add(new WatchUi.MenuItem("Cars & pairing", null, :cars, null));
        add(new WatchUi.MenuItem("Self-test", null, :selfTest, null));
        add(new WatchUi.MenuItem("Bluetooth scan", null, :scan, null));
    }
}

class CarsMenu extends RefreshingMenu {
    function initialize() {
        RefreshingMenu.initialize("Cars");
        refresh();
    }

    function populate() as Void {
        var cars = KeyStore.cars();
        for (var i = 0; i < cars.size(); i++) {
            var sub = cars[i]["vehicleKey"] == null ? "Not paired" : (i == KeyStore.defaultCar() ? "Default" : "Paired");
            add(new WatchUi.MenuItem(KeyStore.carLabel(cars[i]), sub, i, null));
        }
        add(new WatchUi.MenuItem("Add car", null, :add, null));
    }
}

// Yes/no screen: START confirms, BACK cancels. Used instead of
// WatchUi.Confirmation so the app controls which view replaces it.
class ConfirmView extends WatchUi.View {
    private var _prompt as String;

    function initialize(prompt as String) {
        View.initialize();
        _prompt = prompt;
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        Ui.clear(dc);
        var y = Ui.contentTop(dc);
        y = Ui.text(dc, _prompt, Graphics.FONT_XTINY, y);
        Ui.text(dc, "START: yes\nBACK: no", Graphics.FONT_XTINY, y + 8);
    }
}

class ConfirmOperationDelegate extends WatchUi.BehaviorDelegate {
    private var _op as KeyController.Operation;

    function initialize(op as KeyController.Operation) {
        BehaviorDelegate.initialize();
        _op = op;
    }

    function onSelect() as Boolean {
        Flows.pushOperation(_op, getApp().selectedCar, true);
        return true;
    }
}

class ActionsMenuDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() {
        Menu2InputDelegate.initialize();
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        switch (item.getId()) {
            case :lock: Flows.runOperation(KeyController.OP_LOCK); break;
            case :trunk: Flows.runOperation(KeyController.OP_TRUNK); break;
            case :frunk: Flows.confirmOperation("Open frunk? It can't be closed remotely", KeyController.OP_FRUNK); break;
            case :drive: Flows.confirmOperation("Allow driving without a phone key?", KeyController.OP_DRIVE); break;
            case :status: Flows.runOperation(KeyController.OP_STATUS); break;
            case :switchCar: Flows.showSwitchCar(); break;
            case :cars: Flows.showCars(); break;
            case :selfTest: WatchUi.pushView(new SelfTestView(), new SelfTestDelegate(), WatchUi.SLIDE_LEFT); break;
            case :scan: WatchUi.pushView(new ScanView(), new ScanDelegate(), WatchUi.SLIDE_LEFT); break;
        }
    }
}

class SwitchCarDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() {
        Menu2InputDelegate.initialize();
    }

    // Back to the home screen, which shows the newly selected car.
    function onSelect(item as WatchUi.MenuItem) as Void {
        getApp().selectedCar = item.getId() as Number;
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
    }
}

class CarsMenuDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() {
        Menu2InputDelegate.initialize();
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :add) {
            Flows.startAddCar();
        } else {
            Flows.showCar(id as Number);
        }
    }
}

class CarMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var _index as Number;

    function initialize(index as Number) {
        Menu2InputDelegate.initialize();
        _index = index;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        switch (item.getId()) {
            case :pair:
                Flows.showPairIntro(_index);
                break;
            case :vin:
                WatchUi.pushView(new VinView(_index), new WatchUi.BehaviorDelegate(), WatchUi.SLIDE_LEFT);
                break;
            case :setDefault:
                KeyStore.setDefaultCar(_index);
                getApp().selectedCar = _index;
                WatchUi.popView(WatchUi.SLIDE_RIGHT);
                break;
            case :remove:
                WatchUi.pushView(new ConfirmView("Remove this car from the watch?"),
                    new RemoveCarDelegate(_index), WatchUi.SLIDE_LEFT);
                break;
        }
    }
}

class RemoveCarDelegate extends WatchUi.BehaviorDelegate {
    private var _index as Number;

    function initialize(index as Number) {
        BehaviorDelegate.initialize();
        _index = index;
    }

    // Closes this confirmation and the car's menu, back to the (refreshed) cars list.
    function onSelect() as Boolean {
        getApp().controller.cancel(); // a background connection may be using this car's index
        KeyStore.removeCar(_index);
        getApp().selectedCar = KeyStore.defaultCar();
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        return true;
    }
}

class RoleMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var _vin as String;

    function initialize(vin as String) {
        Menu2InputDelegate.initialize();
        _vin = vin;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        Flows.chooseName(_vin, item.getId() as Number);
    }
}

class NameMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var _vin as String;
    private var _role as Number;

    function initialize(vin as String, role as Number) {
        Menu2InputDelegate.initialize();
        _vin = vin;
        _role = role;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var firstCar = KeyStore.carCount() == 0;
        var index = KeyStore.putCar({
            "name" => item.getId() as String,
            "vin" => _vin,
            "role" => _role,
            "vehicleKey" => null
        });
        if (firstCar) {
            KeyStore.setDefaultCar(index);
        }
        getApp().selectedCar = index;
        Flows.showPairIntro(index);
    }
}

// Shows a saved car's full VIN, to compare with the car (Controls > Software).
class VinView extends WatchUi.View {
    private var _index as Number;

    function initialize(index as Number) {
        View.initialize();
        _index = index;
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        Ui.clear(dc);
        var car = KeyStore.getCar(_index);
        if (car == null) {
            return;
        }
        var vin = car["vin"] as String;
        var y = Ui.contentTop(dc);
        y = Ui.text(dc, "VIN", Graphics.FONT_XTINY, y);
        y = Ui.text(dc, vin.substring(0, 9) as String, Graphics.FONT_SMALL, y + 2);
        Ui.text(dc, vin.substring(9, vin.length()) as String, Graphics.FONT_SMALL, y + 2);
    }
}
