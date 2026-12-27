import Toybox.Activity;
import Toybox.ActivityRecording;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.WatchUi;

// ---------------------------------------------------------------- palette (matches the phone app)
// one accent; amber only when something needs fixing. No red/green.
const BG = 0x000000;
const CARD = 0x111418;
const TRACK = 0x1A1F26;
const ACCENT = 0x3DA9FC;   // electric blue: "go now", targets, PRs
const DIM = 0x1E4F73;      // resting ring
const TXT = 0xFFFFFF;
const MUTED = 0x8A8F98;
const AMBER = 0xF5A524;    // needs attention: unsynced sets, double-logged
const INK = 0x00131F;      // text on blue fills
const CENTER = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
const LEFT = Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER;

function clear(dc as Graphics.Dc) as Void {
    dc.setColor(TXT, BG);
    dc.clear();
}

function text(dc as Graphics.Dc, x, y, font, s as String, color) as Void {
    dc.setColor(color, Graphics.COLOR_TRANSPARENT);
    dc.drawText(x, y, font, s, CENTER);
}

// the biggest of the given fonts that fits maxW
function fit(dc as Graphics.Dc, s as String, fonts as Array, maxW) {
    for (var i = 0; i < fonts.size(); i++) {
        if (dc.getTextWidthInPixels(s, fonts[i]) <= maxW) { return fonts[i]; }
    }
    return fonts[fonts.size() - 1];
}

// shorten with "..." until it fits maxW in font
function clip(dc as Graphics.Dc, s as String, font, maxW) as String {
    if (dc.getTextWidthInPixels(s, font) <= maxW) { return s; }
    var n = s.length();
    while (n > 3 && dc.getTextWidthInPixels(s.substring(0, n) + "...", font) > maxW) { n -= 1; }
    return s.substring(0, n) + "...";
}

// progress ring hugging the bezel; frac 0..1, starts at 12 o'clock and runs clockwise
function ring(dc as Graphics.Dc, frac, color) as Void {
    var w = dc.getWidth(), h = dc.getHeight();
    var r = (w < h ? w : h) / 2 - 9;
    dc.setPenWidth(12);
    dc.setColor(TRACK, Graphics.COLOR_TRANSPARENT);
    dc.drawCircle(w / 2, h / 2, r);
    if (frac > 0) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        if (frac >= 1) {
            dc.drawCircle(w / 2, h / 2, r);
        } else {
            var end = 90 - (360 * frac).toNumber();
            dc.drawArc(w / 2, h / 2, r, Graphics.ARC_CLOCKWISE, 90, end < 0 ? end + 360 : end);
        }
    }
    dc.setPenWidth(1);
}

function pill(dc as Graphics.Dc, cx, cy, pw, ph, fill, label as String, ink, font) as Void {
    dc.setColor(fill, Graphics.COLOR_TRANSPARENT);
    dc.fillRoundedRectangle(cx - pw / 2, cy - ph / 2, pw, ph, ph / 2);
    text(dc, cx, cy, font, label, ink);
}

function circleBtn(dc as Graphics.Dc, cx, cy, r, label as String) as Void {
    dc.setColor(TRACK, Graphics.COLOR_TRANSPARENT);
    dc.fillCircle(cx, cy, r);
    text(dc, cx, cy - 2, Graphics.FONT_LARGE, label, ACCENT);
}

// Tap guard: every flow screen puts its main button in about the same spot, so one stray tap
// (or a sleeve/bar brushing the screen) used to chain GO -> DONE -> YES -> RIR and log a set.
// Each screen arms the guard when it appears; taps inside the window are ignored.
// Physical buttons are never guarded.
var gGuardUntil = 0;

function armGuard() as Void {
    gGuardUntil = System.getTimer() + 700;
}

function tapOk() as Boolean {
    return System.getTimer() >= gGuardUntil;
}

function hrLine(hr, target) as String {
    var s = "HR " + (hr == null ? "--" : hr.format("%d"));
    if (target != null) { s += "  /  " + target.format("%d"); }
    return s;
}

// ==================================================================== input
// The Vivoactive 5 turns every screen tap into a SELECT behavior with no position, so with a
// BehaviorDelegate a tap anywhere acted like the START button. The flow screens use a plain
// InputDelegate instead: taps arrive with real coordinates (onTap), START/BACK come in as keys,
// swipes as swipes.
class FlowDelegate extends WatchUi.InputDelegate {
    function initialize() { InputDelegate.initialize(); }

    function onKey(evt as WatchUi.KeyEvent) as Boolean {
        var k = evt.getKey();
        if (k == WatchUi.KEY_ENTER) { return start(); }
        if (k == WatchUi.KEY_ESC) {
            if (!back()) { WatchUi.popView(WatchUi.SLIDE_RIGHT); }
            return true;
        }
        return false;
    }

    function onSwipe(evt as WatchUi.SwipeEvent) as Boolean {
        var d = evt.getDirection();
        if (d == WatchUi.SWIPE_UP) { return nextPage(); }
        if (d == WatchUi.SWIPE_DOWN) { return previousPage(); }
        if (d == WatchUi.SWIPE_RIGHT) {
            if (!back()) { WatchUi.popView(WatchUi.SLIDE_RIGHT); }
            return true;
        }
        return true;
    }

    // overridden per screen
    function start() as Boolean { return true; }
    function back() as Boolean { return false; }      // false = just leave this screen
    function nextPage() as Boolean { return true; }
    function previousPage() as Boolean { return true; }
}

// ==================================================================== number stepper: tap left = minus, right = plus, middle or bottom = OK
class StepperView extends WatchUi.View {
    var title; var value; var step; var minV; var maxV; var dec; var hint = null;

    function initialize(t as String, v as Float, st as Float, mn as Float, mx as Float, decimals as Number) {
        View.initialize();
        title = t; value = v; step = st; minV = mn; maxV = mx; dec = decimals;
    }

    function onShow() as Void { armGuard(); }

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
        text(dc, w / 2, h * 0.17, fit(dc, title, [Graphics.FONT_SMALL, Graphics.FONT_TINY, Graphics.FONT_XTINY], w * 0.62), title, ACCENT);
        if (hint != null) { text(dc, w / 2, h * 0.27, Graphics.FONT_XTINY, hint as String, MUTED); }
        text(dc, w / 2, h * 0.47, Graphics.FONT_NUMBER_HOT, shown(), TXT);
        text(dc, w / 2, h * 0.62, Graphics.FONT_XTINY, "tap - / + or swipe", MUTED);
        circleBtn(dc, w * 0.14, h * 0.47, h * 0.085, "-");
        circleBtn(dc, w * 0.86, h * 0.47, h * 0.085, "+");
        pill(dc, w / 2, h * 0.79, w * 0.42, h * 0.15, ACCENT, "OK", INK, Graphics.FONT_MEDIUM);
    }
}

class StepperDelegate extends FlowDelegate {
    var cb;
    var backCb = null;   // optional: BACK returns to the previous screen instead of dropping the set

    function initialize(callback) {
        FlowDelegate.initialize();
        cb = callback;
    }

    function back() as Boolean {
        if (backCb == null) { return false; }
        backCb.invoke();
        return true;
    }

    function view() as StepperView {
        return WatchUi.getCurrentView()[0] as StepperView;
    }

    function onTap(evt as WatchUi.ClickEvent) as Boolean {
        var xy = evt.getCoordinates();
        var w = System.getDeviceSettings().screenWidth;
        var h = System.getDeviceSettings().screenHeight;
        if (!tapOk()) { return true; }
        // only the OK pill confirms; tapping the number itself does nothing
        if (xy[1] > h * 0.70) { cb.invoke(view().value); }
        else if (xy[0] < w * 0.3) { view().bump(-1); }
        else if (xy[0] > w * 0.7) { view().bump(1); }
        return true;
    }

    function start() as Boolean {
        cb.invoke(view().value);
        return true;
    }

    // swipe up = more, swipe down = less
    function nextPage() as Boolean { view().bump(1); return true; }
    function previousPage() as Boolean { view().bump(-1); return true; }
}

// ==================================================================== "75 x 7 as planned?" one tap when you hit the target
class PlanView extends WatchUi.View {
    var e; var w; var r;

    function initialize(ex, weight, reps) {
        View.initialize();
        e = ex; w = weight; r = reps;
    }

    function onShow() as Void { armGuard(); }

    // weight and reps are two big tappable cards; YES is its own pill at the bottom
    function onUpdate(dc as Graphics.Dc) as Void {
        clear(dc);
        var sw = dc.getWidth(), sh = dc.getHeight();
        text(dc, sw / 2, sh * 0.16, Graphics.FONT_TINY, "AS PLANNED?", MUTED);
        var cw = sw * 0.36, ch = sh * 0.3, cy = sh * 0.44;
        var xs = [sw * 0.3, sw * 0.7];
        var vals = [fmtW(w), r.format("%d")];
        var labs = ["LBS", "REPS"];
        for (var i = 0; i < 2; i++) {
            dc.setColor(CARD, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(xs[i] - cw / 2, cy - ch / 2, cw, ch, 18);
            dc.setColor(TRACK, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(2);
            dc.drawRoundedRectangle(xs[i] - cw / 2, cy - ch / 2, cw, ch, 18);
            dc.setPenWidth(1);
            text(dc, xs[i], cy - ch * 0.08, fit(dc, vals[i], [Graphics.FONT_NUMBER_MILD, Graphics.FONT_LARGE, Graphics.FONT_MEDIUM], cw * 0.9), vals[i], TXT);
            text(dc, xs[i], cy + ch * 0.32, Graphics.FONT_XTINY, labs[i], MUTED);
        }
        text(dc, sw / 2, sh * 0.65, Graphics.FONT_XTINY, "tap a number to change", MUTED);
        pill(dc, sw / 2, sh * 0.81, sw * 0.46, sh * 0.15, ACCENT, "YES", INK, Graphics.FONT_MEDIUM);
    }
}

class PlanDelegate extends FlowDelegate {
    var s; var e; var w; var r;

    function initialize(sess, ex, weight, reps) {
        FlowDelegate.initialize();
        s = sess; e = ex; w = weight; r = reps;
    }

    function yes() as Boolean {
        showRir(s, e, w, r, null, WatchUi.SLIDE_LEFT);
        return true;
    }

    function onTap(evt as WatchUi.ClickEvent) as Boolean {
        if (!tapOk()) { return true; }
        var xy = evt.getCoordinates();
        var sw = System.getDeviceSettings().screenWidth;
        var sh = System.getDeviceSettings().screenHeight;
        if (xy[1] > sh * 0.72) { return yes(); }
        if (xy[1] > sh * 0.27 && xy[1] < sh * 0.62) {
            if (xy[0] < sw / 2) { Flow.editWeight(s, e, w, r); } else { Flow.editReps(s, e, w, r); }
        }
        return true;
    }

    // START button = YES; swipe up = change the weight
    function start() as Boolean {
        return yes();
    }
    function nextPage() as Boolean { Flow.editWeight(s, e, w, r); return true; }

    // BACK cancels the set instead of leaving it half-open
    function back() as Boolean {
        s.inSet = false;
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        return true;
    }
}

// ==================================================================== RIR: tap a tile to pick, then LOG
// A tap only highlights; nothing is logged until LOG (or the START button). The program's target
// RIR starts out picked, so the usual case is still one tap on LOG.
function showRir(s, e as Dictionary, w, r, sel, transition) as Void {
    var v = new RirView(e, w, r, sel);
    WatchUi.switchToView(v, new RirDelegate(s, e, w, r, v), transition);
}

class RirView extends WatchUi.View {
    var e; var w; var r; var sel;

    function initialize(ex, weight, reps, picked) {
        View.initialize();
        e = ex; w = weight; r = reps;
        sel = picked != null ? picked : e["ri"];
        if (sel == null || sel < 0) { sel = 0; }
        if (sel > 3) { sel = 3; }
    }

    function pick(i as Number) as Void {
        sel = i;
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        clear(dc);
        var sw = dc.getWidth(), sh = dc.getHeight();
        var labels = ["0", "1", "2", "3+"];
        text(dc, sw / 2, sh * 0.11, Graphics.FONT_SMALL, "RIR", ACCENT);
        text(dc, sw / 2, sh * 0.195, Graphics.FONT_XTINY, fmtW(w) + " x " + r.format("%d") + " · pick, then LOG", MUTED);
        var target = e["ri"];
        var tw = sw * 0.29, th = sh * 0.19;
        for (var i = 0; i < 4; i++) {
            var c = [sw / 2 + (i % 2 == 0 ? -1 : 1) * sw * 0.155, sh * (i < 2 ? 0.38 : 0.595)];
            var on = i == sel;
            dc.setColor(on ? ACCENT : CARD, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(c[0] - tw / 2, c[1] - th / 2, tw, th, 18);
            if (!on) {
                // the plan's target keeps a blue outline so you can see what you were aiming for
                dc.setColor(i == target ? DIM : TRACK, Graphics.COLOR_TRANSPARENT);
                dc.setPenWidth(i == target ? 3 : 2);
                dc.drawRoundedRectangle(c[0] - tw / 2, c[1] - th / 2, tw, th, 18);
                dc.setPenWidth(1);
            }
            text(dc, c[0], c[1], Graphics.FONT_NUMBER_MILD, labels[i], on ? INK : TXT);
        }
        pill(dc, sw / 2, sh * 0.80, sw * 0.46, sh * 0.13, ACCENT, "LOG @ " + labels[sel], INK, Graphics.FONT_SMALL);
        text(dc, sw / 2, sh * 0.925, Graphics.FONT_XTINY, "+ TAGS", MUTED);
    }

    function onShow() as Void { armGuard(); }
}

class RirDelegate extends FlowDelegate {
    var s; var e; var w; var r; var v;

    function initialize(sess, ex, weight, reps, view) {
        FlowDelegate.initialize();
        s = sess; e = ex; w = weight; r = reps; v = view;
    }

    function onTap(evt as WatchUi.ClickEvent) as Boolean {
        var xy = evt.getCoordinates();
        var sw = System.getDeviceSettings().screenWidth;
        var sh = System.getDeviceSettings().screenHeight;
        if (!tapOk()) { return true; }
        if (xy[1] > sh * 0.87) { return tags(); }
        if (xy[1] > sh * 0.72) { return logIt(); }
        if (xy[1] < sh * 0.27) { return true; }
        // tiles only select
        var col = xy[0] < sw / 2 ? 0 : 1;
        var row = xy[1] < sh * 0.4875 ? 0 : 1;
        v.pick(row * 2 + col);
        return true;
    }

    function logIt() as Boolean {
        Flow.log(s, e, w, r, v.sel, []);
        return true;
    }

    // START button = LOG with whatever is picked (the target unless you changed it)
    function start() as Boolean { return logIt(); }
    function nextPage() as Boolean { return tags(); }

    // BACK goes back to the weight/reps screen so a mistake can still be fixed
    function back() as Boolean {
        WatchUi.switchToView(new PlanView(e, w, r), new PlanDelegate(s, e, w, r), WatchUi.SLIDE_RIGHT);
        return true;
    }

    function tags() as Boolean {
        WatchUi.switchToView(new TagsMenu(v.sel), new TagsDelegate(s, e, w, r, v.sel), WatchUi.SLIDE_UP);
        return true;
    }
}

// ==================================================================== GO screen: rest ring, heart rate vs target, swap
class GoView extends WatchUi.View {
    var s; var e; var variants;

    function initialize(sess, ex, v) {
        View.initialize();
        s = sess; e = ex; variants = v;
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        clear(dc);
        var w = dc.getWidth(), h = dc.getHeight();
        var target = s.restTarget(e);
        var el = s.restElapsed();
        var first = s.lastLogTs == null;
        var ready = first || s.isReady(e);
        // dim ring fills while resting; solid blue when it's time
        ring(dc, ready ? 1.0 : (target > 0 ? el.toFloat() / target : 1.0), ready ? ACCENT : DIM);

        if (variants.size() > 1) { text(dc, w / 2, h * 0.12, Graphics.FONT_XTINY, "SWAP", ACCENT); }
        var name = (e["fs"] == 1 ? "* " : "") + (e["n"] as String);
        var nf = fit(dc, name, [Graphics.FONT_SMALL, Graphics.FONT_TINY, Graphics.FONT_XTINY], w * 0.7);
        text(dc, w / 2, h * 0.21, nf, clip(dc, name, nf, w * 0.72), TXT);

        // the target is the number that matters most, so it's the biggest thing up top
        var d = s.done[e["i"]];
        if (d != null) {
            text(dc, w / 2, h * 0.33, Graphics.FONT_MEDIUM, fmtW((d as Array)[0]) + " x " + ((d as Array)[1] as Number).format("%d"), AMBER);
            text(dc, w / 2, h * 0.42, Graphics.FONT_XTINY, "already logged today", AMBER);
        } else {
            var tt = e["tt"] as String;
            text(dc, w / 2, h * 0.33, fit(dc, tt, [Graphics.FONT_LARGE, Graphics.FONT_MEDIUM, Graphics.FONT_SMALL], w * 0.78), tt, ACCENT);
            var last = e["l"] == null ? "first time" : "last " + fmtW((e["l"] as Array)[0]) + " x " + ((e["l"] as Array)[1] as Number).format("%d");
            if (e["l"] != null && e["lr"] != null) { last = last + " @" + (e["lr"] as Number).format("%d") + "%"; }
            text(dc, w / 2, h * 0.42, Graphics.FONT_XTINY, last, MUTED);
        }

        text(dc, w / 2, h * 0.555, Graphics.FONT_NUMBER_MEDIUM, first ? "--" : mmss(el), TXT);
        text(dc, w / 2, h * 0.655, Graphics.FONT_XTINY, first ? "first set" : (ready ? "READY" : "rest " + mmss(target)), ready ? ACCENT : MUTED);
        var hr = s.heartRate();
        var ht = e["hr"];
        var hrOk = ht != null && hr != null && hr <= ht;
        text(dc, w / 2, h * 0.725, Graphics.FONT_XTINY, hrLine(hr, ht), hrOk ? TXT : MUTED);
        pill(dc, w / 2, h * 0.855, w * 0.4, h * 0.13, ready ? ACCENT : TRACK, "GO", ready ? INK : TXT, Graphics.FONT_MEDIUM);
    }

    function onShow() as Void { armGuard(); }
}

class GoDelegate extends FlowDelegate {
    var s; var e; var variants;

    function initialize(sess, ex, v) {
        FlowDelegate.initialize();
        s = sess; e = ex; variants = v;
    }

    function onTap(evt as WatchUi.ClickEvent) as Boolean {
        if (!tapOk()) { return true; }
        var h = System.getDeviceSettings().screenHeight;
        if (evt.getCoordinates()[1] < h * 0.27 && variants.size() > 1) {
            WatchUi.switchToView(new SwapMenu(variants), new SwapDelegate(s, variants), WatchUi.SLIDE_LEFT);
            return true;
        }
        if (evt.getCoordinates()[1] > h * 0.72) { return start(); }
        return true;
    }

    // swipe up: skip today / swap
    function nextPage() as Boolean {
        WatchUi.pushView(new OptionsMenu(variants.size() > 1), new OptionsDelegate(s, e, variants), WatchUi.SLIDE_UP);
        return true;
    }

    // START button or the GO pill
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
        var t = Store.now() - s.setStartTs;
        var typical = e["ds"] == null ? 45 : e["ds"] as Number;
        ring(dc, typical > 0 ? t.toFloat() / typical : 0.0, ACCENT);
        var name = e["n"] as String;
        text(dc, w / 2, h * 0.2, fit(dc, name, [Graphics.FONT_MEDIUM, Graphics.FONT_SMALL, Graphics.FONT_TINY], w * 0.7), name, TXT);
        text(dc, w / 2, h * 0.3, Graphics.FONT_TINY, e["tt"] as String, ACCENT);
        text(dc, w / 2, h * 0.49, Graphics.FONT_NUMBER_HOT, mmss(t), TXT);
        text(dc, w / 2, h * 0.645, Graphics.FONT_TINY, hrLine(s.heartRate(), null), MUTED);
        pill(dc, w / 2, h * 0.815, w * 0.5, h * 0.16, TXT, "DONE", INK, Graphics.FONT_MEDIUM);
    }

    function onShow() as Void { armGuard(); }
}

class InSetDelegate extends FlowDelegate {
    var s; var e;

    function initialize(sess, ex) {
        FlowDelegate.initialize();
        s = sess; e = ex;
    }

    // only the DONE pill (or START) ends the set -- a bar or sleeve brushing the screen mid-set does nothing
    function onTap(evt as WatchUi.ClickEvent) as Boolean {
        if (!tapOk()) { return true; }
        var h = System.getDeviceSettings().screenHeight;
        if (evt.getCoordinates()[1] > h * 0.72) { Flow.enterWeight(s, e); }
        return true;
    }
    function start() as Boolean {
        Flow.enterWeight(s, e); return true;
    }

    function back() as Boolean {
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
        ring(dc, 0.0, ACCENT);
        var tw = e["tw"].toFloat();
        var pct = (Store.setting("wp", 75) as Number) / 100.0;
        text(dc, w / 2, h * 0.17, Graphics.FONT_TINY, "WARM-UP", ACCENT);
        var name = e["n"] as String;
        text(dc, w / 2, h * 0.27, fit(dc, name, [Graphics.FONT_SMALL, Graphics.FONT_TINY, Graphics.FONT_XTINY], w * 0.72), name, TXT);
        if (Store.setting("wl", false) == true && s.isFirstCompound(e)) {
            text(dc, w / 2, h * 0.38, Graphics.FONT_TINY, "first " + fmtW(roundTo(tw * 0.5)) + " x 5", MUTED);
        }
        text(dc, w / 2, h * 0.52, Graphics.FONT_NUMBER_MEDIUM, fmtW(roundTo(tw * pct)), TXT);
        text(dc, w / 2, h * 0.64, Graphics.FONT_TINY, "x " + (Store.setting("wr", "3-4") as String) + " reps", MUTED);
        pill(dc, w / 2, h * 0.815, w * 0.5, h * 0.16, ACCENT, "DONE", INK, Graphics.FONT_MEDIUM);
    }

    function onShow() as Void { armGuard(); }
}

class WarmupDelegate extends FlowDelegate {
    var s; var e; var variants;

    function initialize(sess, ex, v) {
        FlowDelegate.initialize();
        s = sess; e = ex; variants = v;
    }

    function finish() as Boolean {
        s.warmupFinished(e);
        WatchUi.switchToView(new GoView(s, e, variants), new GoDelegate(s, e, variants), WatchUi.SLIDE_LEFT);
        return true;
    }

    function onTap(evt as WatchUi.ClickEvent) as Boolean {
        if (!tapOk()) { return true; }
        var h = System.getDeviceSettings().screenHeight;
        return evt.getCoordinates()[1] > h * 0.70 ? finish() : true;
    }
    function start() as Boolean {
        return finish();
    }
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
        var total = s.slots().size();
        ring(dc, total > 0 ? s.doneCount().toFloat() / total : 1.0, ACCENT);
        var mins = ((s.lastLogTs != null ? s.lastLogTs : Store.now()) - s.startTs) / 60;
        text(dc, w / 2, h * 0.16, Graphics.FONT_TINY, s.split.toUpper(), ACCENT);
        text(dc, w / 2, h * 0.26, Graphics.FONT_MEDIUM, "DONE", TXT);
        var kc = s.calories();
        var prs = s.bests.size();
        var cells = [[mins.format("%d"), "MIN"], [s.done.size().format("%d"), "SETS"],
                     [kc == null ? "--" : kc.format("%d"), "KCAL"], [prs.format("%d"), prs == 1 ? "PR" : "PRS"]];
        for (var i = 0; i < 4; i++) {
            var cx = w / 2 + (i % 2 == 0 ? -1 : 1) * w * 0.17;
            var cy = h * (i < 2 ? 0.4 : 0.62);
            text(dc, cx, cy, Graphics.FONT_NUMBER_MILD, cells[i][0] as String, i == 3 && prs > 0 ? ACCENT : TXT);
            text(dc, cx, cy + h * 0.095, Graphics.FONT_XTINY, cells[i][1] as String, MUTED);
        }
        text(dc, w / 2, h * 0.86, Graphics.FONT_XTINY,
             Net.lastStatus.equals("synced") ? "sent to phone" : Net.lastStatus, MUTED);
    }
}

class SummaryDelegate extends FlowDelegate {
    function initialize() { FlowDelegate.initialize(); }
    function start() as Boolean {
        WatchUi.popView(WatchUi.SLIDE_DOWN); return true;
    }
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
        var t = Store.now() - c.startTs;
        ring(dc, t / 1800.0, ACCENT);   // a lap of the ring = 30 minutes
        text(dc, w / 2, h * 0.2, Graphics.FONT_SMALL, c.type, ACCENT);
        text(dc, w / 2, h * 0.43, Graphics.FONT_NUMBER_HOT, mmss(t), TXT);
        var hr = (i == null || i.currentHeartRate == null) ? "--" : i.currentHeartRate.format("%d");
        var kc = (i == null || i.calories == null) ? "--" : i.calories.format("%d");
        text(dc, w * 0.36, h * 0.61, Graphics.FONT_NUMBER_MILD, hr, TXT);
        text(dc, w * 0.36, h * 0.69, Graphics.FONT_XTINY, "HR", MUTED);
        text(dc, w * 0.64, h * 0.61, Graphics.FONT_NUMBER_MILD, kc, TXT);
        text(dc, w * 0.64, h * 0.69, Graphics.FONT_XTINY, "KCAL", MUTED);
        pill(dc, w / 2, h * 0.84, w * 0.42, h * 0.13, TRACK, "FINISH", TXT, Graphics.FONT_TINY);
    }
}

class CardioDelegate extends FlowDelegate {
    function initialize() { FlowDelegate.initialize(); }

    function confirm() as Boolean {
        WatchUi.pushView(new ConfirmMenu("Finish cardio?", "Finish & save"), new CardioConfirm(), WatchUi.SLIDE_UP);
        return true;
    }

    // START or the FINISH pill; a sweaty wrist brushing the screen does nothing
    function start() as Boolean {
        return confirm();
    }
    function onTap(evt as WatchUi.ClickEvent) as Boolean {
        var h = System.getDeviceSettings().screenHeight;
        return evt.getCoordinates()[1] > h * 0.76 ? confirm() : true;
    }

    function back() as Boolean { return true; }  // don't lose the recording by accident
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
        var nx = b == null ? "" : "  ·  next " + (b["nx"] as String).toUpper();
        var oz = Store.water();
        var gw = dc.getWidth(), gh = dc.getHeight();
        dc.setColor(0x3DA9FC, Graphics.COLOR_TRANSPARENT);
        dc.drawText(0, gh * 0.22, Graphics.FONT_GLANCE, "LIFT LOG" + nx, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(0xF5F7FA, Graphics.COLOR_TRANSPARENT);
        dc.drawText(0, gh * 0.55, Graphics.FONT_GLANCE, oz.format("%d") + " / " + goal.format("%d") + " oz",
            Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        var frac = goal > 0 ? oz.toFloat() / goal : 0.0;
        if (frac > 1) { frac = 1.0; }
        dc.setColor(0x232A33, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(0, gh * 0.82, gw * 0.9, 6, 3);
        dc.setColor(frac >= 1 ? 0x2CDA94 : 0x3DA9FC, Graphics.COLOR_TRANSPARENT);
        if (frac > 0) { dc.fillRoundedRectangle(0, gh * 0.82, gw * 0.9 * frac, 6, 3); }
    }
}
