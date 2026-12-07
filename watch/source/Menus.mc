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

// ==================================================================== main menu
class MainMenu extends WatchUi.Menu2 {
    function initialize() {
        Menu2.initialize({:title => "Lift Log"});
        build();
    }

    function build() as Void {
        var b = Store.boot();
        var nx = b == null ? "upper" : b["nx"] as String;
        var other = nx.equals("upper") ? "lower" : "upper";
        var saved = Store.get("sess") as Dictionary?;
        if (gSession != null) {
            addItem(new WatchUi.MenuItem("Back to session", (gSession as LiftSession).split.toUpper(), :resume, {}));
        } else if (saved != null && (saved["d"] as String).equals(Store.today())) {
            addItem(new WatchUi.MenuItem("Resume " + (saved["split"] as String).toUpper(), "earlier today", :restore, {}));
        }
        addItem(new WatchUi.MenuItem("Start " + nx.toUpper(), "up next", nx.equals("upper") ? :upper : :lower, {}));
        addItem(new WatchUi.MenuItem("Start " + other.toUpper(), "override", other.equals("upper") ? :upper : :lower, {}));
        var cw = b == null ? 0 : b["cw"];
        addItem(new WatchUi.MenuItem("Cardio", cw.format("%d") + "/" + (Store.setting("cg", 3) as Number).format("%d") + " this week", :cardio, {}));
        var bottle = Store.setting("bo", 32) as Number;
        addItem(new WatchUi.MenuItem("+" + bottle.format("%d") + " oz water", waterLine(), :water, {}));
        addItem(new WatchUi.MenuItem("Water amount", "add or fix", :waterOther, {}));
        var bw = b == null ? null : b["bw"];
        addItem(new WatchUi.MenuItem("Bodyweight", bw == null ? "no entry" : "last " + fmtW((bw as Array)[0]), :bw, {}));
        addItem(new WatchUi.MenuItem("Sync", Net.lastStatus, :sync, {}));
    }

    function waterLine() as String {
        return Store.water().format("%d") + " / " + (Store.setting("wg", 128) as Number).format("%d") + " oz today";
    }
}

class MainDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (Store.boot() == null && (id == :upper || id == :lower || id == :restore)) {
            WatchUi.showToast("Sync first", null);
            Net.sync();
            return;
        }
        if (id == :upper || id == :lower) {
            gSession = new LiftSession(id == :upper ? "upper" : "lower", null);
            openDay();
        } else if (id == :resume) {
            openDay();
        } else if (id == :restore) {
            var saved = Store.get("sess") as Dictionary;
            gSession = new LiftSession(saved["split"], saved);
            openDay();
        } else if (id == :cardio) {
            WatchUi.pushView(new CardioMenu(), new CardioMenuDelegate(), WatchUi.SLIDE_LEFT);
        } else if (id == :water) {
            Store.addWater(Store.setting("bo", 32) as Number);
            item.setSubLabel(Store.water().format("%d") + " / " + (Store.setting("wg", 128) as Number).format("%d") + " oz today");
            WatchUi.showToast("+" + (Store.setting("bo", 32) as Number).format("%d") + " oz", null);
            Net.sync();
        } else if (id == :waterOther) {
            WatchUi.pushView(new StepperView("Water oz (- to fix)", 8.0, 4.0, -64.0, 128.0, 0),
                new StepperDelegate(method(:onWaterAmount)), WatchUi.SLIDE_LEFT);
        } else if (id == :bw) {
            var b = Store.boot();
            var last = (b != null && b["bw"] != null) ? ((b["bw"] as Array)[0]).toFloat() : 145.0;
            WatchUi.pushView(new StepperView("Bodyweight lb", last, 0.2, 80.0, 400.0, 1),
                new StepperDelegate(method(:onBodyweight)), WatchUi.SLIDE_LEFT);
        } else if (id == :sync) {
            Net.sync();
            item.setSubLabel("syncing...");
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
class DayMenu extends WatchUi.Menu2 {
    var s as LiftSession;
    var slots as Array = [];

    function initialize(sess as LiftSession) {
        s = sess;
        Menu2.initialize({:title => s.split.toUpper()});
        build();
    }

    function build() as Void {
        slots = s.slots();
        for (var i = 0; i < slots.size(); i++) {
            var v = slots[i] as Array;
            var e = s.pick(v);
            addItem(new WatchUi.MenuItem(label(v, e), sub(v, e), i, {}));
        }
        addItem(new WatchUi.MenuItem("Finish session", "save to Garmin", :finish, {}));
    }

    function label(v as Array, e as Dictionary) as String {
        var mark = s.slotDone(v) ? "[x] " : (e["fs"] == 1 ? "* " : "");
        return mark + (e["n"] as String);
    }

    function sub(v as Array, e as Dictionary) as String {
        var d = s.done[e["i"]];
        if (d != null) {
            var a = d as Array;
            return "done " + fmtW(a[0]) + "x" + a[1].format("%d") + " @" + a[2].format("%d");
        }
        var t = e["tt"] as String;
        var flag = e["sx"] == true ? " STALL" : (e["up"] == true ? " +" + fmtW(e["st"]) : "");
        return t + flag + (v.size() > 1 ? " (swap)" : "");
    }

    function onShow() as Void {
        gDayMenu = self;
        for (var i = 0; i < slots.size(); i++) {
            var v = slots[i] as Array;
            var e = s.pick(v);
            var item = getItem(i);
            if (item != null) {
                item.setLabel(label(v, e));
                item.setSubLabel(sub(v, e));
                updateItem(item, i);
            }
        }
        refreshTitle();
    }

    function onHide() as Void {
        gDayMenu = null;
    }

    function refreshTitle() as Void {
        var t = s.doneCount().format("%d") + "/" + slots.size().format("%d");
        if (s.lastLogTs != null && !s.inSet) {
            t = "Rest " + mmss(s.restElapsed()) + " · " + t;
        } else {
            t = t + " · ~" + (s.remainingS() / 60).format("%d") + "m";
        }
        var lb = s.leaveByDelta();
        if (lb != null) { t = t + ((lb as Number) >= 0 ? " +" : " ") + (lb as Number).format("%d"); }
        setTitle(t);
    }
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

// ==================================================================== 5-minute prompt
class WaitMenu extends WatchUi.Menu2 {
    function initialize(s) {
        Menu2.initialize({:title => "No set in 5 min"});
        addItem(new WatchUi.MenuItem("Waiting on machine", "tracks gym busyness", :machine, {}));
        addItem(new WatchUi.MenuItem("Swap exercise", "don't wait", :swap, {}));
        addItem(new WatchUi.MenuItem("Still resting", "ask again in 5", :rest, {}));
        addItem(new WatchUi.MenuItem("Other", "water, bathroom, chat", :other, {}));
    }
}

class WaitDelegate extends WatchUi.Menu2InputDelegate {
    var s;

    function initialize(sess) {
        Menu2InputDelegate.initialize();
        s = sess;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :machine) {
            s.startWait("machine");
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        } else if (id == :other) {
            s.startWait("other");
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        } else if (id == :rest) {
            s.snooze();
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        } else {
            s.startWait("machine");
            var target = s.selected != null ? s.ex(s.selected) : null;
            if (target == null) {
                var ss = s.slots();
                for (var i = 0; i < ss.size(); i++) {
                    if (!s.slotDone(ss[i])) { target = s.pick(ss[i]); break; }
                }
            }
            if (target == null) { WatchUi.popView(WatchUi.SLIDE_DOWN); return; }
            var v = Flow.variantsOf(s, target);
            WatchUi.switchToView(new SwapMenu(v), new SwapDelegate(s, v), WatchUi.SLIDE_LEFT);
        }
    }

    function onBack() as Void {
        s.snooze();
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
}

// ==================================================================== tags + log
class TagsMenu extends WatchUi.Menu2 {
    function initialize() {
        Menu2.initialize({:title => "Log it"});
        addItem(new WatchUi.MenuItem("Log set", "tags below are optional", :log, {}));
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
            var pr = false;
            try {
                pr = s.logSet(e, w, r, rir, out);
            } catch (ex) {
                Report.error("logSet " + (e["i"] as String), ex);
            }
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
            WatchUi.showToast(pr ? "PR!" : "Logged", null);
            Net.sync();
        } else {
            chosen[item.getId()] = (item as WatchUi.ToggleMenuItem).isEnabled();
        }
    }

    function onBack() as Void {
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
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

    // after GO -> in-set -> weight -> reps -> RIR -> tags/log
    function enterWeight(s, e as Dictionary) as Void {
        var w = e["tw"] != null ? e["tw"].toFloat() : 0.0;
        var step = (e["st"] as Float).toFloat();
        WatchUi.switchToView(new StepperView(e["n"] as String, w, step > 0 ? step : 1.0, 0.0, 2000.0, (step * 10).toNumber() % 10 == 0 ? 0 : 1),
            new StepperDelegate(new EntryStep(s, e, 0, null, null).method(:done)), WatchUi.SLIDE_LEFT);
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
            var lo = e["l"] == null ? e["lo"] : (e["up"] == true ? e["lo"] : ((e["l"] as Array)[1] as Number) + 1);
            if (lo > e["hi"] && e["st"] != 0) { lo = e["hi"]; }
            WatchUi.switchToView(new StepperView("Reps " + e["lo"].format("%d") + "-" + e["hi"].format("%d"), lo.toFloat(), 1.0, 0.0, 100.0, 0),
                new StepperDelegate(new EntryStep(s, e, 1, v, null).method(:done)), WatchUi.SLIDE_LEFT);
        } else if (stage == 1) {
            WatchUi.switchToView(new StepperView("RIR (3 = 3+)", (e["ri"] as Number).toFloat(), 1.0, 0.0, 3.0, 0),
                new StepperDelegate(new EntryStep(s, e, 2, w, v.toNumber()).method(:done)), WatchUi.SLIDE_LEFT);
        } else {
            WatchUi.switchToView(new TagsMenu(), new TagsDelegate(s, e, w, r, v.toNumber()), WatchUi.SLIDE_LEFT);
        }
    }
}
