import Toybox.Application;
import Toybox.Lang;
import Toybox.Sensor;
import Toybox.Timer;
import Toybox.WatchUi;

var gSession = null;   // LiftSession or null
var gCardio = null;    // CardioSession or null
var gDayMenu = null;   // DayMenu while it's on screen

class LiftLogApp extends Application.AppBase {
    var timer = null;

    function initialize() {
        AppBase.initialize();
    }

    function onStart(state as Dictionary?) as Void {
        if (Toybox has :Sensor) { Sensor.setEnabledSensors([Sensor.SENSOR_HEARTRATE]); }
        timer = new Timer.Timer();
        timer.start(method(:tick), 1000, true);
        Net.sync();
    }

    function onStop(state as Dictionary?) as Void {
        if (timer != null) { timer.stop(); }
    }

    function tick() as Void {
        try {
            if (gSession != null) { (gSession as LiftSession).tick(); }
            if (gDayMenu != null) { (gDayMenu as DayMenu).refreshTitle(); }
        } catch (e) {
            Report.error("tick", e);
        }
        WatchUi.requestUpdate();
    }

    function onSettingsChanged() as Void {
        Net.sync();
    }

    function getInitialView() {
        return [new MainMenu(), new MainDelegate()];
    }

    (:glance)
    function getGlanceView() {
        return [new WaterGlance()];
    }
}

function getApp() as LiftLogApp {
    return Application.getApp() as LiftLogApp;
}
