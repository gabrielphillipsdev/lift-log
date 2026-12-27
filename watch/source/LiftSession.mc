import Toybox.Activity;
import Toybox.ActivityRecording;
import Toybox.Attention;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.WatchUi;

// One lift session: Garmin activity recording, set timing, rest/ready logic, waits and pace.
class LiftSession {
    var id as String;
    var split as String;
    var startTs as Number;
    var rec = null;                  // ActivityRecording.Session
    var done as Dictionary = {};     // exId -> [w, r, rir]
    var chosen as Dictionary = {};   // slot -> exId (today's swap choice)
    var trained as Dictionary = {};  // muscle -> true
    var lastLogTs = null;
    var lastExId = null;
    var selected = null;             // exercise the lifter is heading to next
    var inSet = false;
    var setStartTs = 0;
    var setHr = null;
    var wait = null;                 // open wait record
    var snoozeUntil = 0;
    var idleBuzzed = false;
    var readyBuzzed = false;
    var hrSum = 0;
    var hrN = 0;
    var hrMax = 0;
    var bests as Dictionary = {};    // exId -> best e1RM seen this session
    var warmupDone as Dictionary = {};
    var skipped as Dictionary = {};  // exId -> true (counts as done for the checklist, nothing sent)
    var lastSet = null;              // {"id", "ex", "label"} for undo

    var warmupTs = null;             // when the last warm-up set finished

    // saved = the stored session when resuming after the app was closed (the Garmin recording restarts)
    function initialize(sp as String, saved) {
        split = sp;
        id = Store.newId();
        startTs = Store.now();
        if (saved != null) {
            var d = saved as Dictionary;
            id = d["id"];
            startTs = d["start"];
            done = d["done"];
            chosen = d["chosen"];
            lastLogTs = d["last"];
            lastExId = d["lastEx"];
            if (d["skip"] != null) { skipped = d["skip"]; }
            var ks = done.keys();
            for (var i = 0; i < ks.size(); i++) {
                var e = ex(ks[i]);
                if (e != null) {
                    var m = e["m"] as Array;
                    for (var j = 0; j < m.size(); j++) { trained[m[j]] = true; }
                }
            }
        }
        mergeServer();
        if (Toybox has :ActivityRecording) {
            rec = ActivityRecording.createSession({
                :name => "Lift " + (sp.equals("upper") ? "Upper" : "Lower"),
                :sport => Activity.SPORT_TRAINING,
                :subSport => Activity.SUB_SPORT_STRENGTH_TRAINING
            });
            rec.start();
        }
        save();
    }

    // sets the server already has for today (logged on the phone, or before the app restarted)
    function mergeServer() as Void {
        var b = Store.boot();
        if (b == null || b["td"] == null) { return; }
        var td = b["td"] as Dictionary;
        var ks = td.keys();
        for (var i = 0; i < ks.size(); i++) {
            if (done[ks[i]] != null) { continue; }
            done[ks[i]] = td[ks[i]];
            var e = ex(ks[i]);
            if (e != null) {
                var m = e["m"] as Array;
                for (var j = 0; j < m.size(); j++) { trained[m[j]] = true; }
            }
        }
    }

    // ---------------------------------------------------------------- program helpers
    function exercises() as Array {
        var b = Store.boot();
        return b == null ? [] : b["ex"] as Array;
    }

    function ex(exId) as Dictionary? {
        var all = exercises();
        for (var i = 0; i < all.size(); i++) {
            var e = all[i] as Dictionary;
            if (e["i"].equals(exId)) { return e; }
        }
        return null;
    }

    // slots for this split: Array of Arrays of variants, ordered by slot then rank
    function slots() as Array {
        var bySlot = {};
        var order = [];
        var all = exercises();
        for (var i = 0; i < all.size(); i++) {
            var e = all[i] as Dictionary;
            if (!(e["sp"] as String).equals(split)) { continue; }
            var sl = e["sl"];
            if (bySlot[sl] == null) { bySlot[sl] = []; order.add(sl); }
            (bySlot[sl] as Array).add(e);
        }
        order = sortNums(order);
        var out = [];
        for (var i = 0; i < order.size(); i++) {
            var vs = bySlot[order[i]] as Array;
            out.add(sortByRank(vs));
        }
        return out;
    }

    function pick(variants as Array) as Dictionary {
        var c = chosen[(variants[0] as Dictionary)["sl"]];
        if (c != null) {
            for (var i = 0; i < variants.size(); i++) {
                if ((variants[i] as Dictionary)["i"].equals(c)) { return variants[i]; }
            }
        }
        return variants[0];
    }

    function slotDone(variants as Array) as Boolean {
        for (var i = 0; i < variants.size(); i++) {
            var k = (variants[i] as Dictionary)["i"];
            if (done[k] != null || skipped[k] != null) { return true; }
        }
        return false;
    }

    function sharesMuscle(a as Dictionary, b as Dictionary) as Boolean {
        var ma = a["m"] as Array;
        var mb = b["m"] as Array;
        for (var i = 0; i < ma.size(); i++) {
            for (var j = 0; j < mb.size(); j++) {
                if ((ma[i] as String).equals(mb[j])) { return true; }
            }
        }
        return false;
    }

    // a starred lift that should come before this one and hasn't been done yet
    function pendingStar(e as Dictionary) as Dictionary? {
        if (e["fs"] == 1) { return null; }
        var ss = slots();
        for (var i = 0; i < ss.size(); i++) {
            var v = ss[i] as Array;
            if (slotDone(v)) { continue; }
            var p = pick(v);
            if (p["fs"] == 1 && sharesMuscle(p, e)) { return p; }
        }
        return null;
    }

    function needsWarmup(e as Dictionary) as Boolean {
        if (!(e["wu"] as String).equals("auto") || warmupDone[e["i"]] != null) { return false; }
        var m = e["m"] as Array;
        return m.size() > 0 && trained[m[0]] == null && e["tw"] != null && e["tw"] > 0;
    }

    function isFirstCompound(e as Dictionary) as Boolean {
        return e["fs"] == 1 && done.size() == 0;
    }

    // ---------------------------------------------------------------- rest + ready
    function restTarget(e as Dictionary) as Number {
        var floor = Store.setting("rf", 90) as Number;
        if (warmupTs != null && lastLogTs == warmupTs) { return floor; }
        if (lastExId == null) { return 0; }
        var prev = ex(lastExId);
        if (prev != null && sharesMuscle(prev, e)) { return e["rs"] as Number; }
        return floor;
    }

    function restElapsed() as Number {
        return lastLogTs == null ? 0 : Store.now() - (lastLogTs as Number);
    }

    function heartRate() {
        var info = Activity.getActivityInfo();
        return info == null ? null : info.currentHeartRate;
    }

    // rest time decides; wrist HR mid-lift is too noisy to gate on, so it's shown as info only
    function isReady(e as Dictionary) as Boolean {
        return restElapsed() >= restTarget(e);
    }

    // ---------------------------------------------------------------- pace
    function remainingS() as Number {
        var ss = slots();
        var s = 0;
        for (var i = 0; i < ss.size(); i++) {
            var v = ss[i] as Array;
            if (slotDone(v)) { continue; }
            var p = pick(v);
            s += (p["ds"] as Number) + (p["rs"] as Number) + 60;
        }
        return s;
    }

    function doneCount() as Number {
        var ss = slots();
        var n = 0;
        for (var i = 0; i < ss.size(); i++) { if (slotDone(ss[i] as Array)) { n += 1; } }
        return n;
    }

    // minutes ahead (+) or behind (-) the leave-by time, or null when no leave-by is set
    function leaveByDelta() {
        var lb = Store.setting("lb", null);
        if (lb == null || !(lb instanceof String) || (lb as String).length() < 4) { return null; }
        var parts = splitColon(lb as String);
        if (parts == null) { return null; }
        var t = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        var nowMin = t.hour * 60 + t.min;
        var finishMin = nowMin + remainingS() / 60;
        return (parts[0] * 60 + parts[1]) - finishMin;
    }

    function finishClock() as String {
        var t = Gregorian.info(Time.now().add(new Time.Duration(remainingS())), Time.FORMAT_SHORT);
        var h = t.hour % 12;
        return (h == 0 ? 12 : h).format("%d") + ":" + t.min.format("%02d");
    }

    // ---------------------------------------------------------------- set lifecycle
    function go(e as Dictionary) as Void {
        closeWait();
        inSet = true;
        setStartTs = Store.now();
        setHr = heartRate();
        selected = e["i"];
        idleBuzzed = false;
        if (rec != null) { rec.addLap(); }
        save();
    }

    function logSet(e as Dictionary, w as Float, r as Number, rir as Number, tags as Array, rom) as Boolean {
        var end = Store.now();
        var st = inSet ? setStartTs : end - (e["ds"] as Number);
        var sid = Store.newId();
        var setRec = {
            "id" => sid, "session_id" => id, "ex_id" => e["i"], "start_ts" => st, "end_ts" => end,
            "weight" => w, "reps" => r, "rir" => rir, "hr_start" => setHr, "tags" => tags, "source" => "watch",
            "pos" => done.size() + 1
        };
        // range-tracked lifts (ab wheel etc.) send how far you went, as % of the full movement
        if (rom != null) { setRec["rom"] = rom; }
        Store.enqueue("sets", setRec);
        var lbl = (e["n"] as String) + " " + fmtW(w) + "x" + r.format("%d");
        if (rom != null) { lbl = lbl + " @" + (rom as Number).format("%d") + "%"; }
        lastSet = {"id" => sid, "ex" => e["i"], "label" => lbl};
        done[e["i"]] = rom == null ? [w, r, rir] : [w, r, rir, rom];
        var m = e["m"] as Array;
        for (var i = 0; i < m.size(); i++) { trained[m[i]] = true; }
        lastLogTs = end;
        lastExId = e["i"];
        inSet = false;
        setHr = null;
        readyBuzzed = false;
        idleBuzzed = false;
        snoozeUntil = 0;
        selected = null;
        if (rec != null) { rec.addLap(); }
        pushSession(null);
        save();
        // PR check against the server's best and anything earlier this session
        var e1 = w * (1 + (r + rir) / 30.0);
        var best = e["b"] == null ? 0 : (e["b"] as Float).toFloat();
        if (bests[e["i"]] != null && (bests[e["i"]] as Float) > best) { best = bests[e["i"]]; }
        if (e1 > best && best > 0) {
            bests[e["i"]] = e1;
            buzz(3);
            return true;
        }
        buzz(1);
        return false;
    }

    function warmupFinished(e as Dictionary) as Void {
        warmupDone[e["i"]] = true;
        warmupTs = Store.now();
        lastLogTs = warmupTs;
        readyBuzzed = false;
        idleBuzzed = false;
        selected = e["i"];
    }

    function undoLast() as Void {
        if (lastSet == null) { return; }
        var l = lastSet as Dictionary;
        Store.enqueue("deleted_sets", {"id" => l["id"]});
        done.remove(l["ex"]);
        bests.remove(l["ex"]);
        lastSet = null;
        save();
    }

    function skip(e as Dictionary) as Void {
        skipped[e["i"]] = true;
        selected = null;
        save();
    }

    function swap(e as Dictionary) as Void {
        chosen[e["sl"]] = e["i"];
        save();
    }

    // ---------------------------------------------------------------- waits
    function startWait(kind as String) as Void {
        closeWait();
        var target = selected;
        if (target == null) {
            var ss = slots();
            for (var i = 0; i < ss.size(); i++) {
                if (!slotDone(ss[i] as Array)) { target = pick(ss[i] as Array)["i"]; break; }
            }
        }
        wait = {"id" => Store.newId(), "session_id" => id, "ex_id" => target, "start_ts" => Store.now(), "kind" => kind};
        Store.enqueue("waits", wait);
        save();
    }

    function closeWait() as Void {
        if (wait != null) {
            wait["end_ts"] = Store.now();
            Store.enqueue("waits", wait);
            wait = null;
        }
    }

    // ---------------------------------------------------------------- once a second
    function tick() as Void {
        var hr = heartRate();
        if (hr != null) {
            hrSum += hr;
            hrN += 1;
            if (hr > hrMax) { hrMax = hr; }
        }
        if (lastLogTs == null || inSet) { return; }
        // ready buzz for the exercise the lifter is heading to (or the next one in order)
        if (!readyBuzzed && selected != null) {
            var e = ex(selected);
            if (e != null && isReady(e)) { readyBuzzed = true; buzz(2); }
        }
        // nothing logged for 5 minutes and no GO: ask what's going on
        var idle = Store.setting("ib", 300) as Number;
        if (!idleBuzzed && wait == null && restElapsed() >= idle && Store.now() >= snoozeUntil) {
            idleBuzzed = true;
            buzz(2);
            var wv = new WaitView();
            WatchUi.pushView(wv, new WaitDelegate(self, wv), WatchUi.SLIDE_UP);
        }
    }

    function snooze() as Void {
        snoozeUntil = Store.now() + 300;
        idleBuzzed = false;
    }

    // ---------------------------------------------------------------- finish
    function calories() {
        var info = Activity.getActivityInfo();
        return info == null ? null : info.calories;
    }

    function pushSession(endTs) as Void {
        Store.enqueue("sessions", {
            "id" => id, "kind" => "lift", "split" => split, "start_ts" => startTs, "end_ts" => endTs,
            "kcal" => calories(), "avg_hr" => hrN > 0 ? hrSum / hrN : null, "max_hr" => hrMax > 0 ? hrMax : null,
            "leave_by" => Store.setting("lb", null), "source" => "watch"
        });
    }

    function finish(saveActivity as Boolean) as Void {
        closeWait();
        var end = lastLogTs != null ? lastLogTs : Store.now();
        pushSession(end);
        if (rec != null) {
            rec.stop();
            if (saveActivity && done.size() > 0) { rec.save(); } else { rec.discard(); }
            rec = null;
        }
        Store.put("sess", null);
        Net.sync();
    }

    function save() as Void {
        Store.put("sess", {"id" => id, "split" => split, "start" => startTs, "done" => done, "chosen" => chosen,
                           "last" => lastLogTs, "lastEx" => lastExId, "skip" => skipped, "d" => Store.today()});
    }

    // ---------------------------------------------------------------- utils
    function buzz(n as Number) as Void {
        if (!(Attention has :vibrate)) { return; }
        var p = [];
        for (var i = 0; i < n; i++) {
            p.add(new Attention.VibeProfile(100, 250));
            if (i < n - 1) { p.add(new Attention.VibeProfile(0, 150)); }
        }
        Attention.vibrate(p);
    }

    function splitColon(s as String) {
        var i = s.find(":");
        if (i == null) { return null; }
        var h = s.substring(0, i).toNumber();
        var m = s.substring(i + 1, s.length()).toNumber();
        return (h == null || m == null) ? null : [h, m];
    }

    function sortNums(a as Array) as Array {
        for (var i = 1; i < a.size(); i++) {
            var k = a[i];
            var j = i - 1;
            while (j >= 0 && (a[j] as Number) > (k as Number)) { a[j + 1] = a[j]; j -= 1; }
            a[j + 1] = k;
        }
        return a;
    }

    function sortByRank(a as Array) as Array {
        for (var i = 1; i < a.size(); i++) {
            var k = a[i] as Dictionary;
            var j = i - 1;
            while (j >= 0 && ((a[j] as Dictionary)["rk"] as Number) > (k["rk"] as Number)) { a[j + 1] = a[j]; j -= 1; }
            a[j + 1] = k;
        }
        return a;
    }
}
