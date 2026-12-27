import Toybox.Application;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.WatchUi;

// Upload the queue, then refresh the bootstrap. Web requests ride Bluetooth through the Garmin
// Connect app; when the phone is out of range they fail and everything simply stays queued.
module Net {
    var busy = false;
    var lastStatus = "not synced";
    var sending = null;   // the queue snapshot being uploaded

    function url(path as String) as String {
        return (Application.Properties.getValue("apiUrl") as String) + path;
    }

    function headers() as Dictionary {
        return {
            "Authorization" => "Bearer " + (Application.Properties.getValue("token") as String),
            "Content-Type" => Communications.REQUEST_CONTENT_TYPE_JSON
        };
    }

    function sync() as Void {
        if (busy) { return; }
        var tok = Application.Properties.getValue("token");
        if (tok == null || (tok as String).length() < 10) {
            lastStatus = "add token in Connect IQ app";
            return;
        }
        busy = true;
        var q = Store.get("queue") as Dictionary?;
        if (q == null || Store.queueCount() == 0) {
            fetchBoot();
            return;
        }
        sending = q;
        // the server corrects every timestamp if this watch's clock is off
        var body = {"clock" => Store.now()};
        var ks = q.keys();
        for (var i = 0; i < ks.size(); i++) { body[ks[i]] = q[ks[i]]; }
        Communications.makeWebRequest(url("/api/sync"), body,
            {:method => Communications.HTTP_REQUEST_METHOD_POST, :headers => headers(),
             :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON},
            new Method(Net, :onSynced));
    }

    function onSynced(code as Number, data as Dictionary or String or Null) as Void {
        try {
            handleSynced(code);
        } catch (e) {
            busy = false;
            Report.error("onSynced", e);
        }
    }

    function handleSynced(code as Number) as Void {
        if (code == 200) {
            // drop only what was sent; anything logged while uploading stays queued
            var q = Store.get("queue") as Dictionary?;
            if (q != null && sending != null) {
                var ks = sending.keys();
                for (var i = 0; i < ks.size(); i++) {
                    var sentIds = {};
                    var sent = sending[ks[i]] as Array;
                    for (var j = 0; j < sent.size(); j++) { sentIds[(sent[j] as Dictionary)["id"]] = true; }
                    var cur = q[ks[i]] as Array?;
                    if (cur == null) { continue; }
                    var keep = [];
                    for (var j = 0; j < cur.size(); j++) {
                        var r = cur[j] as Dictionary;
                        if (sentIds[r["id"]] == null) { keep.add(r); }
                    }
                    q[ks[i]] = keep;
                }
                Store.put("queue", q);
            }
            sending = null;
            fetchBoot();
        } else {
            sending = null;
            busy = false;
            lastStatus = code == 401 ? "bad token" : "offline · " + Store.queueCount() + " queued";
            WatchUi.requestUpdate();
        }
    }

    function fetchBoot() as Void {
        Communications.makeWebRequest(url("/api/watch/bootstrap"), null,
            {:method => Communications.HTTP_REQUEST_METHOD_GET, :headers => headers(),
             :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON},
            new Method(Net, :onBoot));
    }

    function onBoot(code as Number, data as Dictionary or String or Null) as Void {
        busy = false;
        if (code != 200 && code != -104 && code != -2 && code != 401) {
            // -104 / -2 = phone not connected; anything else is worth knowing about
            Report.error("boot http", code.format("%d"));
        }
        if (code == 200 && data instanceof Dictionary) {
            Store.put("boot", data);
            if (gSession != null) { (gSession as LiftSession).mergeServer(); }
            // the server total already includes every upload that succeeded
            if (Store.queueCount() == 0) { Store.setWaterBase(data["wt"]); }
            lastStatus = "synced";
        } else {
            lastStatus = code == 401 ? "bad token" : "offline · " + Store.queueCount() + " queued";
        }
        WatchUi.requestUpdate();
    }
}
