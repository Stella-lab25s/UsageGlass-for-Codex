import Foundation

@main struct PolicyTests {
 static func main() throws {
  var state = AlertState()
  let date = Date()
  func check(_ value: Double, _ expected: String?) {
   precondition(state.update(value,reset:date,warning:20,critical:10) == expected)
  }
  check(21,nil)
  check(20,"额度较低")
  check(18,nil)
  check(10,"额度即将用尽")
  state = try JSONDecoder().decode(AlertState.self,from:JSONEncoder().encode(state))
  check(8,nil)
  check(12,nil)
  check(10,nil)
  check(100,"额度已恢复")
  check(100,nil)
  precondition(SyncPolicy.stale(nil,minutes:5))
  precondition(!SyncPolicy.stale(date,minutes:5,now:date.addingTimeInterval(299)))
  precondition(SyncPolicy.stale(date,minutes:5,now:date.addingTimeInterval(300)))
  precondition((0...3).map(SyncPolicy.retryDelay) == [15,60,nil,nil])
  precondition(SyncPolicy.label(.demo,mode:"双额度") == "87% · 94%")
  precondition(SyncPolicy.label(.empty,mode:"5 小时") == "—")
  precondition(SyncPolicy.label(.demo,mode:"仅图标").isEmpty)
  print("Policy tests passed")
 }
}
