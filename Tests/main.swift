import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) { print(ok ? "ok    \(name)" : "FAIL  \(name)"); if !ok { failures += 1 } }

let now = Parser.date("2026-12-22T17:08:00+00:00")!
func at(_ hours: Double) -> Date { now.addingTimeInterval(hours * 3600) }

// Parsing
let full = Data("""
{"five_hour":{"utilization":30.0,"resets_at":"2026-12-22T19:48:00.123456+00:00"},
 "seven_day":{"utilization":5,"resets_at":"2026-12-28T18:08:00+00:00"},
 "seven_day_sonnet":{"utilization":8.9,"resets_at":null},
 "limits":[{"percent":21,"scope":{"model":{"display_name":"Fable"}}},{"percent":30,"scope":null},
           {"percent":0,"scope":{"model":{"display_name":"Other"}}}]}
""".utf8)
let usage = Parser.usage(full)
check(usage?.session?.percent == 30 && usage?.session?.resetsAt != nil, "session, reset time with fraction")
check(usage?.week == Limit(percent: 5, resetsAt: at(145), length: Window.week), "week, reset time without fraction")
check(usage?.models.map(\.name) == ["Sonnet", "Fable"] && usage?.models.first?.percent == 8, "model limits, unused ones hidden")
let noSession = Parser.usage(Data(#"{"five_hour":null,"seven_day":{"utilization":40,"resets_at":null}}"#.utf8))
check(noSession?.session == nil && noSession?.week?.percent == 40, "plan without a session limit")
check(Parser.usage(Data(#"{"error":"x"}"#.utf8)) == nil, "unknown format is rejected")
check(Parser.usage(Data("<html>".utf8)) == nil, "web page is rejected")

let grants = Data("""
{"cedar_ember":{"eligible":true,"grants":[{"resets_left":1,"ends_at":"2026-12-25T07:08:00+00:00"},
 {"resets_left":2,"paused":true,"ends_at":"2026-12-25T07:08:00+00:00"},{"resets_left":1,"ends_at":"2026-12-01T00:00:00+00:00"}]}}
""".utf8)
check(Parser.grants(grants, now: now) == ResetGrants(count: 1, expiresAt: at(62)), "limit resets skip paused and past ones")
check(Format.countdown(to: at(62), now: now) == "2d 14h", "countdown in days")
check(Format.countdown(to: at(2 + 40.0 / 60), now: now) == "2h 40m", "countdown in hours")

// Cookies
let org = "0f8fad5b-d9cb-469f-a165-70867728950e"
check(Cookie.normalize("Cookie: a=b; sessionKey=test\n; lastActiveOrg=\(org)") == "a=b; sessionKey=test; lastActiveOrg=\(org)", "cookie header is cleaned")
check(Cookie.normalize("sk-ant-test") == "sessionKey=sk-ant-test", "bare session key")
check(Cookie.normalize("a=b") == nil && Cookie.normalize("") == nil, "cookie without a session key is rejected")
check(Cookie.organization(in: "x=1; lastActiveOrg=\(org)") == org, "organization id")
check(Cookie.organization(in: "lastActiveOrg=../../evil") == nil, "unsafe organization id is rejected")

check(Cookie.normalizeChatGPT("a=b; __Secure-next-auth.session-token=x") != nil
    && Cookie.normalizeChatGPT("cookie: __Secure-next-auth.session-token.0=x; __Secure-next-auth.session-token.1=y")?.hasPrefix("__Secure") == true, "ChatGPT cookie, whole or split")
check(Cookie.normalizeChatGPT("sessionKey=sk-ant-test") == nil, "Claude cookie is rejected for ChatGPT")

// ChatGPT
func codex(_ plan: String, _ limits: String) -> Usage? { Parser.chatGPT(Data(#"{"plan_type":"\#(plan)","rate_limit":\#(limits)}"#.utf8)) }
let epoch = Int(at(2).timeIntervalSince1970)
let pro = codex("pro", #"{"primary_window":{"used_percent":20,"limit_window_seconds":18000,"reset_at":\#(epoch)},"secondary_window":{"used_percent":7,"limit_window_seconds":604800,"reset_at":\#(epoch)}}"#)
check(pro?.plan == "Pro" && pro?.session == Limit(percent: 20, resetsAt: at(2)) && pro?.week?.percent == 7, "Pro plan with both windows")
let weekly = codex("free", #"{"primary_window":{"used_percent":12,"limit_window_seconds":604800,"reset_at":\#(epoch)},"secondary_window":null}"#)
check(weekly?.plan == "Free" && weekly?.session == nil && weekly?.week?.percent == 12, "a weekly window in first place is still the week")
let month = codex("free", #"{"primary_window":{"used_percent":100,"limit_window_seconds":2592000,"reset_at":\#(epoch)}}"#)
check(month.map { Verdict.make($0, for: "Codex", now: now).title } == "Month limit reached", "monthly window")
check(codex("free", "null").map { Verdict.make($0, for: "Codex", now: now).title } == "No limits right now", "account without limits")
check(Parser.chatGPT(Data(#"{"detail":"x"}"#.utf8)) == nil, "unknown ChatGPT format is rejected")
let left3 = Parser.features(Data(#"{"limits_progress":[{"feature_name":"image_gen","remaining":3},{"feature_name":"some_thing","remaining":1},{"feature_name":"bad"}]}"#.utf8))
check(left3 == [Feature(name: "Images", left: 3), Feature(name: "Some thing", left: 1)], "features left, broken entries skipped")

// Gemini
func google(_ json: String) -> Data { Data((")]}'\n\n" + json).utf8) }
let gemini = google(#"[{"data":{"viewer":{"status":{}}}},{"data":{"viewer":{"if_can_see_usage_limits":{"rpcs":{"getUsageInfo":{"subscriptionTier":"TIER1","pools":[{"poolType":"GXU_WEEKLY","percentageUsed":0.29,"gxu":{"windowRefreshesAt":"2026-12-28T18:08:00Z"}},{"poolType":"GXU_FIVE_HOURLY","percentageUsed":0.996,"gxu":{"windowRefreshesAt":"2026-12-22T19:08:00.123456789Z"}}]}}}}}}]"#)
let g = (try? Parser.gemini(gemini)) ?? nil
check(g?.session?.percent == 99 && g?.session?.resetsAt != nil && g?.week == Limit(percent: 29, resetsAt: at(145), length: Window.week) && g?.plan == "Pro", "Gemini limits, from a later part of the reply")
let refused = google(#"[{"data":{"viewer":{"if_can_see_usage_limits":null}},"errors":[{"extensions":{"status":{"code":16}}}]}]"#)
check((try? Parser.gemini(refused)) == .some(nil), "Gemini refusal is not a format error")
for (body, name) in [("[]", "empty"), ("<html>", "web page"), (#"[{"data":{"viewer":{"other":1}}}]"#, "changed")] {
    var failure: Failure?
    do { _ = try Parser.gemini(Data(body.utf8)) } catch { failure = error as? Failure }
    check(failure == .format, "Gemini \(name) reply is a format error")
}
check(Cookie.normalizeGemini("NID=1; __Secure-1PSID=x") != nil && Cookie.normalizeGemini("NID=1") == nil, "Gemini cookie")

// Verdicts
func verdict(_ session: Int, _ left: Double, week: Int = 5, weekLeft: Double = 145) -> Verdict {
    Verdict.make(Usage(session: Limit(percent: session, resetsAt: at(left)), week: Limit(percent: week, resetsAt: at(weekLeft))), now: now)
}
let left = 2 + 40.0 / 60
check(verdict(30, left).title == "Plenty of room" && verdict(30, left).detail.contains("64%"), "calm, projected 64%")
check(verdict(72, left).title == "Going fast" && verdict(72, left).detail.contains("1h\u{a0}45m"), "fast, limit hit 1h 45m early")
check(verdict(100, left).title == "Session limit reached", "session limit reached")
check(verdict(10, left, week: 100).title == "Weekly limit reached", "weekly limit wins")
check(verdict(9, 4.9).title == "Just getting started", "no pace guess in the first minutes")
check(verdict(95, 0.1).title == "Almost out", "almost out near the reset")
check(verdict(5, left, week: 60, weekLeft: 120).title == "Week is going fast", "weekly pace")
check(verdict(30, -1).title == "Ready when you are", "past reset time is not used")
check(Verdict.make(noSession!, now: now).title == "Plenty of room", "verdict without a session")

// Notifications
check(Alerts.next(percent: 72, last: 0) == (50, 50), "one alert, for the highest step")
check(Alerts.next(percent: 74, last: 50) == (nil, 50), "no repeat")
check(Alerts.next(percent: 3, last: 90) == (nil, 0), "new session starts over")

print(failures == 0 ? "All passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
