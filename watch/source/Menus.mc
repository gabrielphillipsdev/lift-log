import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

function fmtW(w) as String {
    if (w == null) { return "-"; }
    var f = w.toFloat();
    return f == f.toNumber() ? f.toNumber().format("%d") : f.format("%.1f");
}

function mmss(s as Number) as String {
    return (s / 60).format("%d") + ":" + (s % 60).format("%02d");
}

// ==================================================================== custom rows (main menu + day list)
// A dot on the left says what kind of row it is; the focused row gets a card behind it.
class RowItem extends WatchUi.CustomMenuItem {
    var label as String;
    var sub;
    var mark;   // :dot, :done, :star, :todo, :stall, :action
    var color;

    function initialize(id, l as String, sb, mk, c) {
        CustomMenuItem.initialize(id, {});
        label = l; sub = sb; mark = mk; color = c;
    }

    function setSub(sb) as Void { sub = sb; }

    function refresh() as Void {}

    function draw(dc as Graphics.Dc) as Void {
        refresh();
        var w = dc.getWidth(), h = dc.getHeight();
        var foc = isFocused();
        if (mark == :action) {
            pill(dc, w / 2, h / 2, w * 0.56, h * 0.62, foc ? color : TRACK, label, foc ? INK : TXT, Graphics.FONT_SMALL);
            return;
        }
        if (foc) {
            dc.setColor(CARD, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(w * 0.07, 3, w * 0.86, h - 6, 20);
        }
        var cx = w * 0.17, cy = h / 2, r = h * 0.14;
        if (r > 13) { r = 13; }
        if (mark == :done) {
            dc.setColor(ACCENT, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(cx, cy, r);
            dc.setColor(INK, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(3);
            dc.drawLine(cx - r * 0.45, cy, cx - r * 0.1, cy + r * 0.38);
            dc.drawLine(cx - r * 0.1, cy + r * 0.38, cx + r * 0.5, cy - r * 0.35);
            dc.setPenWidth(1);
        } else if (mark == :dot) {
            dc.setColor(color, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(cx, cy, r * 0.6);
        } else {
            dc.setColor(mark == :star ? ACCENT : (mark == :stall ? AMBER : TRACK), Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(3);
            dc.drawCircle(cx, cy, r);
            dc.setPenWidth(1);
            if (mark == :star) { text(dc, cx, cy, Graphics.FONT_XTINY, "*", ACCENT); }
        }
        // unfocused rows: one line; the focused row gets the detail line too
        var x = w * 0.27, maxW = w * 0.62;
        var hasSub = foc && sub != null && (sub as String).length() > 0;
        var lf = foc ? fit(dc, label, [Graphics.FONT_SMALL, Graphics.FONT_TINY], maxW) : Graphics.FONT_TINY;
        dc.setColor(mark == :done && !foc ? MUTED : TXT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, hasSub ? cy - h * 0.16 : cy, lf, clip(dc, label, lf, maxW), LEFT);
        if (hasSub) {
            dc.setColor(mark == :stall ? AMBER : ACCENT, Graphics.COLOR_TRANSPARENT);
            dc.drawText(x, cy + h * 0.19, Graphics.FONT_XTINY, clip(dc, sub as String, Graphics.FONT_XTINY, maxW), LEFT);
        }
    }
}

class MainTitle extends WatchUi.Drawable {
    function initialize() { Drawable.initialize({}); }

    function draw(dc as Graphics.Dc) as Void {
        var w = dc.getWidth(), h = dc.getHeight();
        var b = Store.boot();
        text(dc, w / 2, h * 0.5, Graphics.FONT_TINY, "LIFT LOG", ACCENT);
        var dd = b == null || b["dd"] == null ? 0 : b["dd"] as Number;
        text(dc, w / 2, h * 0.82, Graphics.FONT_XTINY,
             dd > 0 ? dd.format("%d") + " double-logged" : Net.lastStatus, dd > 0 ? AMBER : MUTED);
    }
}

// ==================================================================== main menu
class MainMenu extends WatchUi.CustomMenu {
    function initialize() {
        var h = System.getDeviceSettings().screenHeight;
        CustomMenu.initialize((h * 0.2).toNumber(), BG, {:focusItemHeight => (h * 0.24).toNumber(), :title => new MainTitle()});
        build();
    }

    function build() as Void {
        var b = Store.boot();
        var nx = b == null ? "upper" : b["nx"] as String;
        var other = nx.equals("upper") ? "lower" : "upper";
        var saved = Store.get("sess") as Dictionary?;
        if (gSession != null) {
            addItem(new RowItem(:resume, "Back to session", (gSession as LiftSession).split.toUpper(), :dot, ACCENT));
        } else if (saved != null && (saved["d"] as String).equals(Store.today())) {
            addItem(new RowItem(:restore, "Resume " + (saved["split"] as String).toUpper(), "earlier today", :dot, ACCENT));
        }
        addItem(new RowItem(nx.equals("upper") ? :upper : :lower, "Start " + nx.toUpper(), "up next", :dot, ACCENT));
        addItem(new RowItem(other.equals("upper") ? :upper : :lower, "Start " + other.toUpper(), "override", :dot, TRACK));
        var cw = b == null ? 0 : b["cw"];
        addItem(new RowItem(:cardio, "Cardio", cw.format("%d") + "/" + (Store.setting("cg", 3) as Number).format("%d") + " this week", :dot, 0xA78BFA));
        var bottle = Store.setting("bo", 32) as Number;
        addItem(new RowItem(:water, "+" + bottle.format("%d") + " oz water", waterLine(), :dot, ACCENT));
        addItem(new RowItem(:waterOther, "Water amount", "add or fix", :dot, TRACK));
        var bw = b == null ? null : b["bw"];
        addItem(new RowItem(:bw, "Bodyweight", bw == null ? "no entry" : "last " + fmtW((bw as Array)[0]), :dot, TRACK));
        addItem(new RowItem(:sync, "Sync", Net.lastStatus, :dot, TRACK));
    }

    function waterLine() as String {
        return Store.water().format("%d") + " / " + (Store.setting("wg", 128) as Number).format("%d") + " oz today";
    }
}

class MainDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        var row = item as RowItem;
        if (Store.boot() == null && (id == :upper || id == :lower || id == :restore)) {
            WatchUi.showToast("Sync first", null);
            Net.sync();
            return;
        }
        // A lift is already recording (backed out of the list between sets): any lift row just
        // goes back to it -- creating a second recording session crashes the app.
        if (gSession != null && (id == :upper || id == :lower || id == :restore || id == :resume)) {
            openDay();
            return;
        }
        if (gSession != null && id == :cardio) {
            WatchUi.showToast("Finish the lift first", null);
            return;
        }
        if (gCardio != null && (id == :upper || id == :lower || id == :restore)) {
            WatchUi.showToast("Finish cardio first", null);
            return;
        }
        if (id == :upper || id == :lower) {
            gSession = new LiftSession(id == :upper ? "upper" : "lower", null);
            openDay();
        } else if (id == :resume) {
            openDay();
        } else if (id == :restore) {
            // the row can be stale (session already finished): nothing to resume then
            var saved = Store.get("sess") as Dictionary?;
            if (saved == null) { WatchUi.showToast("Session already finished", null); return; }
            gSession = new LiftSession(saved["split"], saved);
            openDay();
        } else if (id == :cardio) {
            WatchUi.pushView(new CardioMenu(), new CardioMenuDelegate(), WatchUi.SLIDE_LEFT);
        } else if (id == :water) {
            Store.addWater(Store.setting("bo", 32) as Number);
            row.setSub(Store.water().format("%d") + " / " + (Store.setting("wg", 128) as Number).format("%d") + " oz today");
            WatchUi.showToast("+" + (Store.setting("bo", 32) as Number).format("%d") + " oz", null);
            Net.sync();
        } else if (id == :waterOther) {
            WatchUi.pushView(new StepperView("Water oz", 8.0, 4.0, -64.0, 128.0, 0),
                new StepperDelegate(method(:onWaterAmount)), WatchUi.SLIDE_LEFT);
        } else if (id == :bw) {
            var b = Store.boot();
            var last = (b != null && b["bw"] != null) ? ((b["bw"] as Array)[0]).toFloat() : 145.0;
            WatchUi.pushView(new StepperView("Bodyweight lb", last, 0.2, 80.0, 400.0, 1),
                new StepperDelegate(method(:onBodyweight)), WatchUi.SLIDE_LEFT);
        } else if (id == :sync) {
            Net.sync();
            row.setSub("syncing...");
        }
        WatchUi.requestUpdate();
    }

    function onWaterAmount(v as Float) as Void {
        Store.addWater(v.toNumber());
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        WatchUi.showToast("Water " + Store.water().format("%d") + " oz", null);
        Net.sync();
    }

    function onBodyweight(v as Float) as Void {
        Store.enqueue("bodyweight", {"id" => Store.newId(), "lb" => v, "ts" => Store.now()});
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        WatchUi.showToast("Saved " + fmtW(v) + " lb", null);
        Net.sync();
    }

    function openDay() as Void {
        var m = new DayMenu(gSession as LiftSession);
        WatchUi.pushView(m, new DayDelegate(m), WatchUi.SLIDE_LEFT);
    }
}

// ==================================================================== the day's list
class DayTitle extends WatchUi.Drawable {
    var s;

    function initialize(sess) {
        Drawable.initialize({});
        s = sess;
    }

    function draw(dc as Graphics.Dc) as Void {
        var w = dc.getWidth(), h = dc.getHeight();
        var total = s.slots().size();
        text(dc, w / 2, h * 0.5, Graphics.FONT_TINY, s.split.toUpper() + "  " + s.doneCount().format("%d") + "/" + total.format("%d"), ACCENT);
        var t;
        if (s.lastLogTs != null && !s.inSet) {
            t = "rest " + mmss(s.restElapsed()) + " · " + (s.remainingS() / 60).format("%d") + "m";
        } else {
            t = (s.remainingS() / 60).format("%d") + "m · done " + s.finishClock();
        }
        var lb = s.leaveByDelta();
        var late = lb != null && (lb as Number) < 0;
        var q = Store.queueCount();
        if (q > 0 && !Net.lastStatus.equals("synced")) {
            // sets that haven't reached the server yet (phone in a locker, Garmin Connect asleep)
            text(dc, w / 2, h * 0.8, Graphics.FONT_XTINY, q.format("%d") + " not synced yet", AMBER);
            return;
        }
        if (lb != null) { t = t + " · " + ((lb as Number) >= 0 ? "+" : "") + (lb as Number).format("%d"); }
        text(dc, w / 2, h * 0.8, Graphics.FONT_XTINY, t, late ? AMBER : MUTED);
    }
}

class DayItem extends RowItem {
    var s; var v;

    function initialize(sess, variants as Array, idx) {
        RowItem.initialize(idx, "", null, :todo, TRACK);
        s = sess; v = variants;
    }

    function refresh() as Void {
        var e = s.pick(v);
        label = e["n"] as String;
        if (s.skipped[e["i"]] != null) {
            mark = :todo;
            sub = "skipped today";
            return;
        }
        var d = s.done[e["i"]];
        if (d != null) {
            var a = d as Array;
            mark = :done;
            sub = fmtW(a[0]) + " x " + a[1].format("%d") + "  @" + a[2].format("%d");
            return;
        }
        mark = e["sx"] == true ? :stall : (e["fs"] == 1 ? :star : :todo);
        var t = e["tt"] as String;
        var flag = e["sx"] == true ? "  STALL" : (e["up"] == true ? "  +" + fmtW(e["st"]) : "");
        sub = t + flag;
    }
}

class UndoItem extends RowItem {
    var s;

    function initialize(sess) {
        RowItem.initialize(:undo, "Undo last set", null, :dot, TRACK);
        s = sess;
    }

    function refresh() as Void {
        var l = s.lastSet;
        sub = l == null ? "nothing to undo" : (l as Dictionary)["label"];
    }
}

class DayMenu extends WatchUi.CustomMenu {
    var s as LiftSession;
    var slots as Array = [];

    function initialize(sess as LiftSession) {
        s = sess;
        var h = System.getDeviceSettings().screenHeight;
        CustomMenu.initialize((h * 0.2).toNumber(), BG, {:focusItemHeight => (h * 0.25).toNumber(), :title => new DayTitle(sess)});
        build();
    }

    function build() as Void {
        slots = s.slots();
        for (var i = 0; i < slots.size(); i++) {
            addItem(new DayItem(s, slots[i] as Array, i));
        }
        addItem(new UndoItem(s));
        addItem(new RowItem(:finish, "FINISH", null, :action, ACCENT));
    }

    function onShow() as Void {
        gDayMenu = self;
        WatchUi.requestUpdate();
    }

    function onHide() as Void {
        gDayMenu = null;
    }

    function refreshTitle() as Void {}
}

class DayDelegate extends WatchUi.Menu2InputDelegate {
    var m as DayMenu;

    function initialize(menu as DayMenu) {
        Menu2InputDelegate.initialize();
        m = menu;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :finish) {
            WatchUi.pushView(new ConfirmMenu("Finish session?", "Finish & save"), new FinishConfirm(), WatchUi.SLIDE_UP);
            return;
        }
        if (id == :undo) {
            if (m.s.lastSet == null) { return; }
            WatchUi.pushView(new ConfirmMenu("Undo " + ((m.s.lastSet as Dictionary)["label"] as String) + "?", "Undo it"),
                             new UndoConfirm(m.s), WatchUi.SLIDE_UP);
            return;
        }
        var v = m.slots[id as Number] as Array;
        Flow.open(m.s, m.s.pick(v), v);
    }

    function onBack() as Void {
        // leaving the list keeps the session running; it's resumable from the main menu
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
    }
}

// Garmin's Confirmation view pops itself after onResponse, which also pops whatever
// view we switch to there — so confirmations are a two-item Menu2 instead.
class ConfirmMenu extends WatchUi.Menu2 {
    function initialize(title as String, yes as String) {
        Menu2.initialize({:title => title});
        addItem(new WatchUi.MenuItem(yes, null, :yes, {}));
        addItem(new WatchUi.MenuItem("Cancel", null, :no, {}));
    }
}

class FinishConfirm extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }

    function onSelect(item as WatchUi.MenuItem) as Void {
        if (item.getId() != :yes || gSession == null) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            return;
        }
        var s = gSession as LiftSession;
        s.finish(true);
        gSession = null;
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);            // the confirm menu
        WatchUi.switchToView(new SummaryView(s), new SummaryDelegate(), WatchUi.SLIDE_UP);  // replaces the day list
    }

    function onBack() as Void { WatchUi.popView(WatchUi.SLIDE_DOWN); }
}

class UndoConfirm extends WatchUi.Menu2InputDelegate {
    var s;

    function initialize(sess) { Menu2InputDelegate.initialize(); s = sess; }

    function onSelect(item as WatchUi.MenuItem) as Void {
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        if (item.getId() == :yes) { s.undoLast(); WatchUi.showToast("Undone", null); Net.sync(); }
    }

    function onBack() as Void { WatchUi.popView(WatchUi.SLIDE_DOWN); }
}

// swipe up on the GO screen
class OptionsMenu extends WatchUi.Menu2 {
    function initialize(canSwap as Boolean) {
        Menu2.initialize({:title => "Options"});
        if (canSwap) { addItem(new WatchUi.MenuItem("Swap exercise", null, :swap, {})); }
        addItem(new WatchUi.MenuItem("Skip today", "counts as done", :skip, {}));
        addItem(new WatchUi.MenuItem("Back", null, :back, {}));
    }
}

class OptionsDelegate extends WatchUi.Menu2InputDelegate {
    var s; var e; var variants;

    function initialize(sess, ex, v) { Menu2InputDelegate.initialize(); s = sess; e = ex; variants = v; }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);            // this menu
        if (id == :skip) {
            s.skip(e);
            WatchUi.popView(WatchUi.SLIDE_RIGHT);            // the GO screen, back to the list
            WatchUi.showToast("Skipped", null);
        } else if (id == :swap) {
            WatchUi.switchToView(new SwapMenu(variants), new SwapDelegate(s, variants), WatchUi.SLIDE_LEFT);
        }
    }

    function onBack() as Void { WatchUi.popView(WatchUi.SLIDE_DOWN); }
}

// ==================================================================== "★ X first?"
class StarMenu extends WatchUi.Menu2 {
    function initialize(star as Dictionary) {
        Menu2.initialize({:title => "* " + (star["n"] as String) + " first?"});
        addItem(new WatchUi.MenuItem("Go to it", star["n"], :go, {}));
        addItem(new WatchUi.MenuItem("Do it anyway", "machine taken etc.", :anyway, {}));
    }
}

class StarDelegate extends WatchUi.Menu2InputDelegate {
    var s; var e; var star; var variants;

    function initialize(sess, ex, st, v) {
        Menu2InputDelegate.initialize();
        s = sess; e = ex; star = st; variants = v;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        if (item.getId() == :go) {
            Flow.afterStar(s, star, Flow.variantsOf(s, star));
        } else {
            Flow.afterStar(s, e, variants);
        }
    }
}

// ==================================================================== swap
class SwapMenu extends WatchUi.Menu2 {
    function initialize(variants as Array) {
        Menu2.initialize({:title => "Swap"});
        for (var i = 0; i < variants.size(); i++) {
            var v = variants[i] as Dictionary;
            addItem(new WatchUi.MenuItem((i + 1).format("%d") + ". " + (v["n"] as String), v["it"], i, {}));
        }
    }
}

class SwapDelegate extends WatchUi.Menu2InputDelegate {
    var s; var variants;

    function initialize(sess, v) {
        Menu2InputDelegate.initialize();
        s = sess; variants = v;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var e = variants[item.getId() as Number] as Dictionary;
        s.swap(e);
        s.selected = e["i"];
        WatchUi.switchToView(new GoView(s, e, variants), new GoDelegate(s, e, variants), WatchUi.SLIDE_LEFT);
    }
}

// ==================================================================== 5-minute prompt: pick a row, then OK
// This screen pops up on its own (with a buzz), often while you're mid-adjustment, so a tap only
// highlights a row and nothing happens until OK. It also ignores taps for its first second.
class WaitView extends WatchUi.View {
    var sel = -1;
    const LABELS = ["Waiting on machine", "Swap exercise", "Still resting", "Other"];

    function initialize() { View.initialize(); }

    function onShow() as Void { gGuardUntil = System.getTimer() + 1000; }

    function pick(i as Number) as Void {
        if (i < 0) { i = 0; }
        if (i > 3) { i = 3; }
        sel = i;
        WatchUi.requestUpdate();
    }

    function rowY(i as Number) { return 0.275 + i * 0.13; }

    function onUpdate(dc as Graphics.Dc) as Void {
        clear(dc);
        var w = dc.getWidth(), h = dc.getHeight();
        text(dc, w / 2, h * 0.13, Graphics.FONT_SMALL, "No set in 5 min", ACCENT);
        var rw = w * 0.74, rh = h * 0.11;
        for (var i = 0; i < 4; i++) {
            var cy = h * rowY(i);
            var on = i == sel;
            dc.setColor(on ? ACCENT : CARD, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(w / 2 - rw / 2, cy - rh / 2, rw, rh, rh / 2);
            var lab = LABELS[i] as String;
            text(dc, w / 2, cy, fit(dc, lab, [Graphics.FONT_TINY, Graphics.FONT_XTINY], rw * 0.9), lab, on ? INK : TXT);
        }
        if (sel < 0) {
            pill(dc, w / 2, h * 0.84, w * 0.40, h * 0.12, TRACK, "pick one", MUTED, Graphics.FONT_TINY);
        } else {
            pill(dc, w / 2, h * 0.84, w * 0.40, h * 0.12, ACCENT, "OK", INK, Graphics.FONT_MEDIUM);
        }
    }
}

class WaitDelegate extends FlowDelegate {
    var s; var v;

    function initialize(sess, view) {
        FlowDelegate.initialize();
        s = sess; v = view;
    }

    function onTap(evt as WatchUi.ClickEvent) as Boolean {
        if (!tapOk()) { return true; }
        var xy = evt.getCoordinates();
        var h = System.getDeviceSettings().screenHeight;
        var y = xy[1].toFloat() / h;
        if (y > 0.77) { return start(); }
        for (var i = 0; i < 4; i++) {
            if ((y - v.rowY(i)).abs() < 0.062) { v.pick(i); break; }
        }
        return true;
    }

    // swipe / buttons move the highlight; START confirms
    function nextPage() as Boolean { v.pick(v.sel + 1); return true; }
    function previousPage() as Boolean { v.pick(v.sel < 0 ? 0 : v.sel - 1); return true; }

    function start() as Boolean {
        if (v.sel < 0) { return true; }
        choose(v.sel);
        return true;
    }

    // BACK = still resting
    function back() as Boolean {
        s.snooze();
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        return true;
    }

    function choose(i as Number) as Void {
        if (i == 0) {
            s.startWait("machine");
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        } else if (i == 3) {
            s.startWait("other");
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        } else if (i == 2) {
            s.snooze();
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        } else {
            s.startWait("machine");
            var target = s.selected != null ? s.ex(s.selected) : null;
            if (target == null) {
                var ss = s.slots();
                for (var k = 0; k < ss.size(); k++) {
                    if (!s.slotDone(ss[k])) { target = s.pick(ss[k]); break; }
                }
            }
            if (target == null) { WatchUi.popView(WatchUi.SLIDE_DOWN); return; }
            var vs = Flow.variantsOf(s, target);
            WatchUi.switchToView(new SwapMenu(vs), new SwapDelegate(s, vs), WatchUi.SLIDE_LEFT);
        }
    }
}

// ==================================================================== tags + log
class TagsMenu extends WatchUi.Menu2 {
    function initialize(rir) {
        Menu2.initialize({:title => "Tags"});
        addItem(new WatchUi.MenuItem("Log set", "RIR " + (rir >= 3 ? "3+" : rir.format("%d")) + " + tags below", :log, {}));
        var tags = Store.setting("tg", []) as Array;
        for (var i = 0; i < tags.size(); i++) {
            addItem(new WatchUi.ToggleMenuItem(tags[i] as String, null, i, false, {}));
        }
    }
}

class TagsDelegate extends WatchUi.Menu2InputDelegate {
    var s; var e; var w; var r; var rir;
    var chosen = {};

    function initialize(sess, ex, weight, reps, rr) {
        Menu2InputDelegate.initialize();
        s = sess; e = ex; w = weight; r = reps; rir = rr;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        if (item.getId() == :log) {
            var tags = Store.setting("tg", []) as Array;
            var out = [];
            var ks = chosen.keys();
            for (var i = 0; i < ks.size(); i++) { if (chosen[ks[i]] == true) { out.add(tags[ks[i] as Number]); } }
            Flow.log(s, e, w, r, rir, out);
        } else {
            chosen[item.getId()] = (item as WatchUi.ToggleMenuItem).isEnabled();
        }
    }

    // BACK returns to the RIR screen with the same pick (it used to drop out of the set)
    function onBack() as Void {
        showRir(s, e, w, r, rir, WatchUi.SLIDE_DOWN);
    }
}

// ==================================================================== cardio
class CardioMenu extends WatchUi.Menu2 {
    function initialize() {
        Menu2.initialize({:title => "Cardio"});
        var types = Store.setting("ct", ["Seated Bike"]) as Array;
        for (var i = 0; i < types.size(); i++) { addItem(new WatchUi.MenuItem(types[i] as String, null, i, {})); }
    }
}

class CardioMenuDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var types = Store.setting("ct", ["Seated Bike"]) as Array;
        gCardio = new CardioSession(types[item.getId() as Number] as String);
        WatchUi.switchToView(new CardioView(), new CardioDelegate(), WatchUi.SLIDE_LEFT);
    }
}

// ==================================================================== flow between screens
module Flow {
    function variantsOf(s, e as Dictionary) as Array {
        var ss = s.slots();
        for (var i = 0; i < ss.size(); i++) {
            var v = ss[i] as Array;
            if ((v[0] as Dictionary)["sl"] == e["sl"]) { return v; }
        }
        return [e];
    }

    function open(s, e as Dictionary, variants as Array) as Void {
        s.selected = e["i"];
        s.readyBuzzed = false;
        var star = s.pendingStar(e);
        if (star != null) {
            WatchUi.pushView(new StarMenu(star), new StarDelegate(s, e, star, variants), WatchUi.SLIDE_LEFT);
            return;
        }
        afterStar(s, e, variants);
    }

    function afterStar(s, e as Dictionary, variants as Array) as Void {
        s.selected = e["i"];
        if (s.needsWarmup(e)) {
            WatchUi.pushView(new WarmupView(s, e), new WarmupDelegate(s, e, variants), WatchUi.SLIDE_LEFT);
        } else {
            WatchUi.pushView(new GoView(s, e, variants), new GoDelegate(s, e, variants), WatchUi.SLIDE_LEFT);
        }
    }

    // planned reps: one more than last time at the same load, the bottom of the range after a weight jump
    function plannedReps(e as Dictionary) as Number {
        var lo = e["l"] == null ? e["lo"] : (e["up"] == true ? e["lo"] : ((e["l"] as Array)[1] as Number) + 1);
        if (lo > e["hi"]) { lo = e["hi"]; }
        return lo as Number;
    }

    // after DONE: "75 x 7 as planned?" -> RIR tile logs it. CHANGE opens the steppers.
    function enterWeight(s, e as Dictionary) as Void {
        var w = e["tw"] != null ? e["tw"].toFloat() : 0.0;
        if (w <= 0 && e["rg"] != true) { stepWeight(s, e); return; }
        var r = plannedReps(e);
        WatchUi.switchToView(new PlanView(e, w, r), new PlanDelegate(s, e, w, r), WatchUi.SLIDE_LEFT);
    }

    function stepWeight(s, e as Dictionary) as Void {
        var w = e["tw"] != null ? e["tw"].toFloat() : 0.0;
        var step = e["st"] == null ? 5.0 : (e["st"] as Float).toFloat();
        var v = new StepperView("Weight", w, step > 0 ? step : 1.0, 0.0, 2000.0, (step * 10).toNumber() % 10 == 0 ? 0 : 1);
        v.hint = e["n"] as String;
        WatchUi.switchToView(v, new StepperDelegate(new EntryStep(s, e, 0, null, null).method(:done)), WatchUi.SLIDE_LEFT);
    }

    // edit just one number from the plan screen, then land back on it
    function editWeight(s, e as Dictionary, w, r) as Void {
        var step = e["st"] == null ? 5.0 : (e["st"] as Float).toFloat();
        if (step <= 0) { step = 1.0; }
        var v = new StepperView("Weight", (w == null ? 0.0 : w).toFloat(), step, 0.0, 2000.0, (step * 10).toNumber() % 10 == 0 ? 0 : 1);
        v.hint = e["n"] as String;
        var d = new StepperDelegate(new PlanEdit(s, e, w, r, 0).method(:done));
        d.backCb = new PlanEdit(s, e, w, r, 0).method(:back);
        WatchUi.switchToView(v, d, WatchUi.SLIDE_LEFT);
    }

    function editReps(s, e as Dictionary, w, r) as Void {
        var v = new StepperView("Reps", r.toFloat(), 1.0, 0.0, 100.0, 0);
        v.hint = "range " + e["lo"].format("%d") + "-" + e["hi"].format("%d");
        var d = new StepperDelegate(new PlanEdit(s, e, w, r, 1).method(:done));
        d.backCb = new PlanEdit(s, e, w, r, 1).method(:back);
        WatchUi.switchToView(v, d, WatchUi.SLIDE_LEFT);
    }

    function log(s, e as Dictionary, w, r, rir, tags as Array) as Void {
        if (e["rg"] == true) { showRange(s, e, w, r, rir, tags); return; }
        commit(s, e, w, r, rir, tags, null);
    }

    // range picker: 10% steps, starts on last time's range (+10 if you hit the top of the rep range there)
    function showRange(s, e as Dictionary, w, r, rir, tags as Array) as Void {
        var lr = e["lr"];
        var start = lr == null ? 50 : lr as Number;
        var hint = lr == null ? "% of full range" : "last " + start.format("%d") + "%";
        var l = e["l"];
        if (lr != null && l != null && ((l as Array)[1] as Number) >= (e["hi"] as Number) && start < 100) {
            start = start + 10;
            if (start > 100) { start = 100; }
            hint = "hit " + (e["hi"] as Number).format("%d") + " last · +10%";
        }
        var v = new StepperView("Range %", start.toFloat(), 10.0, 0.0, 100.0, 0);
        v.hint = hint;
        var step = new RangeStep(s, e, w, r, rir, tags);
        var d = new StepperDelegate(step.method(:done));
        d.backCb = step.method(:back);
        WatchUi.switchToView(v, d, WatchUi.SLIDE_LEFT);
    }

    function commit(s, e as Dictionary, w, r, rir, tags as Array, rom) as Void {
        var pr = false;
        try {
            pr = s.logSet(e, w, r, rir, tags, rom);
        } catch (ex) {
            Report.error("logSet " + (e["i"] as String), ex);
        }
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        WatchUi.showToast(pr ? "PR!" : "Logged", null);
        Net.sync();
    }
}

// one-number edit from the plan screen: OK keeps the new value, BACK keeps the old one
class PlanEdit {
    var s; var e; var w; var r; var which;

    function initialize(sess, ex, weight, reps, wh) {
        s = sess; e = ex; w = weight; r = reps; which = wh;
    }

    function done(v as Float) as Void {
        if (which == 0) { w = v; } else { r = v.toNumber(); }
        back();
    }

    function back() as Void {
        WatchUi.switchToView(new PlanView(e, w, r), new PlanDelegate(s, e, w, r), WatchUi.SLIDE_RIGHT);
    }
}

// carries the values through the three steppers
class EntryStep {
    var s; var e; var stage; var w; var r;

    function initialize(sess, ex, st, weight, reps) {
        s = sess; e = ex; stage = st; w = weight; r = reps;
    }

    function done(v as Float) as Void {
        if (stage == 0) {
            var lo = Flow.plannedReps(e);
            var rv = new StepperView("Reps", lo.toFloat(), 1.0, 0.0, 100.0, 0);
            rv.hint = fmtW(v) + "  ·  range " + e["lo"].format("%d") + "-" + e["hi"].format("%d");
            WatchUi.switchToView(rv, new StepperDelegate(new EntryStep(s, e, 1, v, null).method(:done)), WatchUi.SLIDE_LEFT);
        } else {
            showRir(s, e, w, v.toNumber(), null, WatchUi.SLIDE_LEFT);
        }
    }
}

// range screen: OK logs the set with that range, BACK returns to RIR with the same pick
class RangeStep {
    var s; var e; var w; var r; var rir; var tags;

    function initialize(sess, ex, weight, reps, rr, tg) {
        s = sess; e = ex; w = weight; r = reps; rir = rr; tags = tg;
    }

    function done(v as Float) as Void {
        Flow.commit(s, e, w, r, rir, tags, v.toNumber());
    }

    function back() as Void {
        showRir(s, e, w, r, rir, WatchUi.SLIDE_RIGHT);
    }
}
