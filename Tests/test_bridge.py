import importlib.util, pathlib, unittest
spec=importlib.util.spec_from_file_location("bridge",pathlib.Path(__file__).parents[1]/"scripts/fetch_usage.py")
bridge=importlib.util.module_from_spec(spec);spec.loader.exec_module(bridge)
class ParsingTests(unittest.TestCase):
 def test_separate_windows(self):
  result=bridge.normalize({"planType":"pro"},{"rateLimits":{"primary":{"usedPercent":32,"resetsAt":1800000000,"windowDurationMins":300},"secondary":{"usedPercent":80,"resetsAt":1801000000,"windowDurationMins":10080}}})
  self.assertEqual(result["quotas"][0]["remaining"],68)
  self.assertEqual(result["quotas"][1]["reset"],1801000000-978307200)
  self.assertEqual(result["quotas"][1]["remaining"],20)
 def test_empty_is_unknown(self):
  self.assertIsNone(bridge.normalize({}, {})["quotas"][0]["remaining"])
 def test_bucket_selection_and_clamping(self):
  result=bridge.normalize({}, {"rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":120,"windowDurationMins":300}}}})
  self.assertEqual(result["quotas"][0]["remaining"],0)

 def test_weekly_only_not_five_hour(self):
  result=bridge.normalize({}, {"rateLimits":{"primary":{"usedPercent":6,"windowDurationMins":10080}}})
  self.assertIsNone(result["quotas"][0]["remaining"])
  self.assertEqual(result["quotas"][1]["remaining"],94)
 def test_unrecognized_duration_not_guessed(self):
  result=bridge.normalize({}, {"rateLimits":{"primary":{"usedPercent":6}}})
  self.assertIsNone(result["quotas"][0]["remaining"])
  self.assertIsNone(result["quotas"][1]["remaining"])

 def test_reset_count_and_null_details(self):
  result=bridge.normalize({}, {"rateLimitResetCredits":{"availableCount":2,"credits":None}})
  self.assertEqual(result["resetCredits"]["availableCount"],2)
  self.assertIsNone(result["resetCredits"]["credits"])
 def test_missing_resets_not_zero(self):
  self.assertIsNone(bridge.normalize({}, {})["resetCredits"])
 def test_reset_detail_expiry(self):
  result=bridge.normalize({}, {"rateLimitResetCredits":{"availableCount":1,"credits":[{"id":"reset1","status":"available","expiresAt":1800000000}]}})
  self.assertEqual(result["resetCredits"]["credits"][0]["expiresAt"],1800000000-978307200)
