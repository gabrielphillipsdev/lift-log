import Toybox.Activity;
import Toybox.ActivityRecording;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

const PIN = 0xF5D547;
const DUST = 0x8B929C;
const STEEL = 0x7FA8C9;
const CENTER = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;

function clear(dc as Graphics.Dc) as Void {
    dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
    dc.clear();
}

function text(dc as Graphics.Dc, x, y, font, s as String, color) as Void {
    dc.setColor(color, Graphics.COLOR_TRANSPARENT);
    dc.drawText(x, y, font, s, CENTER);
}

// ==================================================================== number stepper: tap left = minus, right = plus, middle or START = done
class StepperView extends WatchUi.View {
    var title; var value; var step; var minV; var maxV; var dec;

    function initialize(t as String, v as Float, st as Float, mn as Float, mx as Float, decimals as Number) {
        View.initialize();
        title = t; value = v; step = st; minV = mn; maxV = mx; dec = decimals;
    }

    function shown() as String {
        return dec == 0 ? value.toNumber().format("%d") : value.format("%." + dec.format("%d") + "f");
    }

    function bump(dir as Number) as Void {
        value = value + dir * step;
        if (value < minV) { value = minV; }
        if (value > maxV) { value = maxV; }
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        clear(dc);
        var w = dc.getWidth(), h = dc.getHeight();
        text(dc, w / 2, h * 0.2, Graphics.FONT_SMALL, title, DUST);
        text(dc, w / 2, h * 0.47, Graphics.FONT_NUMBER_HOT, shown(), Graphics.COLOR_WHITE);
        text(dc, w * 0.12, h * 0.47, Graphics.FONT_LARGE, "-", PIN);
        text(dc, w * 0.88, h * 0.47, Graphics.FONT_LARGE, "+", PIN);
        dc.setColor(PIN, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(w * 0.3, h * 0.72, w * 0.4, h * 0.13, 12);
        text(dc, w / 2, h * 0.785, Graphics.FONT_SMALL, "OK", Graphics.COLOR_BLACK);
    }
}

class StepperDelegate extends WatchUi.BehaviorDelegate {
    var cb;

    function initialize(callback) {
        BehaviorDelegate.initialize();
        cb = callback;
    }

    function view() as StepperView {
        return WatchUi.getCurrentView()[0] as StepperView;
    }

    function onTap(evt as WatchUi.ClickEvent) as Boolean {
        var xy = evt.getCoordinates();
        var w = System.getDeviceSettings().screenWidth;
        var h = System.getDeviceSettings().screenHeight;
        if (xy[1] > h * 0.68) { cb.invoke(view().value); }
        else if (xy[0] < w / 3) { view().bump(-1); }
        else if (xy[0] > w * 2 / 3) { view().bump(1); }
        else { cb.invoke(view().value); }
        return true;
    }

    function onSelect() as Boolean {
        cb.invoke(view().value);
        return true;
    }

    function onNextPage() as Boolean { view().bump(-1); return true; }
    function onPreviousPage() as Boolean { view().bump(1); return true; }
}

// ==================================================================== GO screen: rest, heart rate vs target, swap
class GoView extends WatchUi.View {
    var s; var e; var variants;

    function initialize(sess, ex, v) {
        View.initialize();
        s = sess; e = ex; variants = v;
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        clear(dc);
        var w = dc.getWidth(), h = dc.getHeight();
        var name = (e["fs"] == 1 ? "* " : "") + (e["n"] as String);
        text(dc, w / 2, h * 0.13, Graphics.FONT_XTINY, variants.size() > 1 ? "tap here to swap" : "", STEEL);
        text(dc, w / 2, h * 0.22, Graphics.FONT_SMALL, name, Graphics.COLOR_WHITE);
        var last = e["l"] == null ? "no history" : "last " + fmtW((e["l"] as Array)[0]) + "x" + ((e["l"] as Array)[1] as Number).format("%d");
        text(dc, w / 2, h * 0.31, Graphics.FONT_XTINY, last + " · " + (e["tt"] as String), DUST);
        var target = s.restTarget(e);
        var el = s.restElapsed();
        var ready = s.lastLogTs == null || s.isReady(e);
        text(dc, w / 2, h * 0.45, Graphics.FONT_NUMBER_MEDIUM, s.lastLogTs == null ? "--:--" : mmss(el), ready ? PIN : Graphics.COLOR_WHITE);
        text(dc, w / 2, h * 0.57, Graphics.FONT_XTINY, target > 0 ? "rest " + mmss(target) : "first set", DUST);
        var hr = s.heartRate();
        var ht = e["hr"];
        text(dc, w / 2, h * 0.65, Graphics.FONT_XTINY,
            "HR " + (hr == null ? "--" : hr.format("%d")) + (ht == null ? "" : " > " + ht.format("%d")), DUST);
        dc.setColor(ready ? PIN : 0x333A44, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(w / 2, h * 0.83, h * 0.1);
        text(dc, w / 2, h * 0.83, Graphics.FONT_SMALL, "GO", ready ? Graphics.COLOR_BLACK : Graphics.COLOR_WHITE);
    }
}

class GoDelegate extends WatchUi.BehaviorDelegate {
    var s; var e; var variants;

    function initialize(sess, ex, v) {
        BehaviorDelegate.initialize();
        s = sess; e = ex; variants = v;
    }

    function onTap(evt as WatchUi.ClickEvent) as Boolean {
        var h = System.getDeviceSettings().screenHeight;
        if (evt.getCoordinates()[1] < h * 0.27 && variants.size() > 1) {
            WatchUi.switchToView(new SwapMenu(variants), new SwapDelegate(s, variants), WatchUi.SLIDE_LEFT);
            return true;
        }
        if (evt.getCoordinates()[1] > h * 0.68) { return start(); }
        return true;
    }

    function onSelect() as Boolean { return start(); }

    function start() as Boolean {
        s.go(e);
        WatchUi.switchToView(new InSetView(s, e), new InSetDelegate(s, e), WatchUi.SLIDE_UP);
        return true;
    }
}

// ==================================================================== during the set
class InSetView extends WatchUi.View {
    var s; var e;

    function initialize(sess, ex) {
        View.initialize();
        s = sess; e = ex;
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        clear(dc);
        var w = dc.getWidth(), h = dc.getHeight();
        text(dc, w / 2, h * 0.2, Graphics.FONT_SMALL, e["n"] as String, Graphics.COLOR_WHITE);
        text(dc, w / 2, h * 0.3, Graphics.FONT_XTINY, e["tt"] as String, DUST);
        text(dc, w / 2, h * 0.48, Graphics.FONT_NUMBER_HOT, mmss(Store.now() - s.setStartTs), PIN);
        var hr = s.heartRate();
        text(dc, w / 2, h * 0.63, Graphics.FONT_XTINY, "HR " + (hr == null ? "--" : hr.format("%d")), DUST);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(w * 0.25, h * 0.74, w * 0.5, h * 0.13, 12);
        text(dc, w / 2, h * 0.805, Graphics.FONT_SMALL, "DONE", Graphics.COLOR_BLACK);
    }
}

class InSetDelegate extends WatchUi.BehaviorDelegate {
    var s; var e;

    function initialize(sess, ex) {
        BehaviorDelegate.initialize();
        s = sess; e = ex;
    }

    function onTap(evt as WatchUi.ClickEvent) as Boolean { Flow.enterWeight(s, e); return true; }
    function onSelect() as Boolean { Flow.enterWeight(s, e); return true; }

    function onBack() as Boolean {
        // cancel the set (e.g. tapped GO by mistake)
        s.inSet = false;
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        return true;
    }
}

// ==================================================================== warm-up
class WarmupView extends WatchUi.View {
    var s; var e;

    function initialize(sess, ex) {
        View.initialize();
        s = sess; e = ex;
    }

    function roundTo(v as Float) as Float {
        var st = (e["st"] as Float).toFloat();
        if (st <= 0) { return v; }
        return (v / st + 0.5).toNumber() * st;
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        clear(dc);
        var w = dc.getWidth(), h = dc.getHeight();
        var tw = e["tw"].toFloat();
        var pct = (Store.setting("wp", 75) as Number) / 100.0;
        text(dc, w / 2, h * 0.2, Graphics.FONT_SMALL, "Warm-up", DUST);
        text(dc, w / 2, h * 0.3, Graphics.FONT_XTINY, e["n"] as String, Graphics.COLOR_WHITE);
        if (Store.setting("wl", false) == true && s.isFirstCompound(e)) {
            text(dc, w / 2, h * 0.42, Graphics.FONT_SMALL, fmtW(roundTo(tw * 0.5)) + " x 5", DUST);
        }
        text(dc, w / 2, h * 0.55, Graphics.FONT_NUMBER_MEDIUM, fmtW(roundTo(tw * pct)) + " x " + (Store.setting("wr", "3-4") as String), PIN);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(w * 0.25, h * 0.74, w * 0.5, h * 0.13, 12);
        text(dc, w / 2, h * 0.805, Graphics.FONT_SMALL, "DONE", Graphics.COLOR_BLACK);
    }
}

class WarmupDelegate extends WatchUi.BehaviorDelegate {
    var s; var e; var variants;

    function initialize(sess, ex, v) {
        BehaviorDelegate.initialize();
        s = sess; e = ex; variants = v;
    }

    function finish() as Boolean {
        s.warmupFinished(e);
        WatchUi.switchToView(new GoView(s, e, variants), new GoDelegate(s, e, variants), WatchUi.SLIDE_LEFT);
        return true;
    }

    function onTap(evt as WatchUi.ClickEvent) as Boolean { return finish(); }
    function onSelect() as Boolean { return finish(); }
}

// ==================================================================== after the session
class SummaryView extends WatchUi.View {
    var s;

    function initialize(sess) {
        View.initialize();
        s = sess;
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        clear(dc);
        var w = dc.getWidth(), h = dc.getHeight();
        var mins = ((s.lastLogTs != null ? s.lastLogTs : Store.now()) - s.startTs) / 60;
        text(dc, w / 2, h * 0.2, Graphics.FONT_SMALL, s.split.toUpper() + " done", PIN);
        text(dc, w / 2, h * 0.38, Graphics.FONT_MEDIUM, s.done.size().format("%d") + " sets · " + mins.format("%d") + " min", Graphics.COLOR_WHITE);
        var kc = s.calories();
        text(dc, w / 2, h * 0.5, Graphics.FONT_SMALL, kc == null ? "" : kc.format("%d") + " kcal", DUST);
        text(dc, w / 2, h * 0.6, Graphics.FONT_SMALL, s.bests.size().format("%d") + " PR" + (s.bests.size() == 1 ? "" : "s"), PIN);
        text(dc, w / 2, h * 0.75, Graphics.FONT_XTINY, Net.lastStatus, DUST);
    }
}

class SummaryDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }
    function onSelect() as Boolean { WatchUi.popView(WatchUi.SLIDE_DOWN); return true; }
    function onTap(evt as WatchUi.ClickEvent) as Boolean { WatchUi.popView(WatchUi.SLIDE_DOWN); return true; }
}

// ==================================================================== cardio
class CardioSession {
    var type; var id; var startTs; var rec = null;
    var hrSum = 0; var hrN = 0; var hrMax = 0;

    function initialize(t as String) {
        type = t;
        id = Store.newId();
        startTs = Store.now();
        var sport = Activity.SPORT_CYCLING;
        var sub = Activity.SUB_SPORT_INDOOR_CYCLING;
        var lower = t.toLower();
        if (lower.find("tread") != null) { sport = Activity.SPORT_RUNNING; sub = Activity.SUB_SPORT_TREADMILL; }
        else if (lower.find("stair") != null) { sport = Activity.SPORT_FITNESS_EQUIPMENT; sub = Activity.SUB_SPORT_STAIR_CLIMBING; }
        else if (lower.find("walk") != null) { sport = Activity.SPORT_WALKING; sub = Activity.SUB_SPORT_GENERIC; }
        rec = ActivityRecording.createSession({:name => t, :sport => sport, :subSport => sub});
        rec.start();
    }

    function info() { return Activity.getActivityInfo(); }

    function sample() as Void {
        var i = info();
        if (i != null && i.currentHeartRate != null) {
            hrSum += i.currentHeartRate; hrN += 1;
            if (i.currentHeartRate > hrMax) { hrMax = i.currentHeartRate; }
        }
    }

    function stop() as Void {
        var i = info();
        rec.stop();
        rec.save();
        Store.enqueue("sessions", {"id" => id, "kind" => "cardio", "cardio_type" => type, "start_ts" => startTs,
            "end_ts" => Store.now(), "kcal" => i == null ? null : i.calories,
            "avg_hr" => hrN > 0 ? hrSum / hrN : null, "max_hr" => hrMax > 0 ? hrMax : null, "source" => "watch"});
        Net.sync();
    }
}

class CardioView extends WatchUi.View {
    function initialize() { View.initialize(); }

    function onUpdate(dc as Graphics.Dc) as Void {
        clear(dc);
        if (gCardio == null) { return; }
        var c = gCardio as CardioSession;
        c.sample();
        var w = dc.getWidth(), h = dc.getHeight();
        var i = c.info();
        text(dc, w / 2, h * 0.2, Graphics.FONT_SMALL, c.type, STEEL);
        text(dc, w / 2, h * 0.42, Graphics.FONT_NUMBER_HOT, mmss(Store.now() - c.startTs), Graphics.COLOR_WHITE);
        var hr = (i == null || i.currentHeartRate == null) ? "--" : i.currentHeartRate.format("%d");
        var kc = (i == null || i.calories == null) ? "--" : i.calories.format("%d");
        text(dc, w / 2, h * 0.6, Graphics.FONT_SMALL, "HR " + hr + " · " + kc + " kcal", DUST);
        text(dc, w / 2, h * 0.8, Graphics.FONT_XTINY, "START to finish", DUST);
    }
}

class CardioDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }

    function onSelect() as Boolean {
        WatchUi.pushView(new ConfirmMenu("Finish cardio?", "Finish & save"), new CardioConfirm(), WatchUi.SLIDE_UP);
        return true;
    }

    function onBack() as Boolean { return true; }  // don't lose the recording by accident
}

class CardioConfirm extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }

    function onSelect(item as WatchUi.MenuItem) as Void {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);            // the confirm menu
        if (item.getId() == :yes && gCardio != null) {
            (gCardio as CardioSession).stop();
            gCardio = null;
            WatchUi.popView(WatchUi.SLIDE_DOWN);             // the cardio screen
            WatchUi.showToast("Cardio saved", null);
        }
    }

    function onBack() as Void { WatchUi.popView(WatchUi.SLIDE_DOWN); }
}

// ==================================================================== glance (swipe from the watch face)
(:glance)
class WaterGlance extends WatchUi.GlanceView {
    function initialize() { GlanceView.initialize(); }

    function onUpdate(dc as Graphics.Dc) as Void {
        var b = Store.boot();
        var goal = b == null ? 128 : (b["set"] as Dictionary)["wg"];
        var nx = b == null ? "" : " · next " + (b["nx"] as String).toUpper();
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(0, dc.getHeight() * 0.3, Graphics.FONT_GLANCE, "LIFT LOG" + nx, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(0x7FA8C9, Graphics.COLOR_TRANSPARENT);
        dc.drawText(0, dc.getHeight() * 0.72, Graphics.FONT_GLANCE, "Water " + Store.water().format("%d") + "/" + goal.format("%d") + " oz",
            Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}
