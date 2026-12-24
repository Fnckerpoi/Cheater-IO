import unittest
from pathlib import Path
from ota609_transfer_plan import build_plan
from ota609_offline_sender import Offline609Sender,Reply,State
class SenderTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls): cls.plan=build_plan(Path("../../firmware-research/strix-1.0.7.15/candidate/T10715-CROWN2-1.0.7.15-lab.zip")) if Path("../../firmware-research/strix-1.0.7.15/candidate/T10715-CROWN2-1.0.7.15-lab.zip").exists() else []
    def test_empty_plan_rejected(self):
        with self.assertRaises(ValueError): Offline609Sender([],"device")
    def test_order_and_completion_with_synthetic_plan(self):
        plan=[type("F",(),{"frame_type":x})() for x in [4,5,6,7,7]]
        s=Offline609Sender(plan,"device-A")
        for frame in plan:
            self.assertTrue(s.send_next())
            result = s.send_next(Reply(frame.frame_type))
            if frame is not plan[-1]: self.assertTrue(result)
        self.assertEqual(s.result["state"],"complete")
        self.assertFalse(s.result["authorizedForInstall"])
    def test_disconnect_fails_closed(self):
        s=Offline609Sender([type("F",(),{"frame_type":4})()],"device")
        self.assertTrue(s.send_next()); s.disconnect(); self.assertEqual(s.result["state"],"failed"); self.assertFalse(s.result["transferSent"])
    def test_cancel_stops_before_next_frame(self):
        s=Offline609Sender([type("F",(),{"frame_type":4})()],"device"); self.assertTrue(s.cancel()); self.assertFalse(s.send_next()); self.assertEqual(s.result["state"],"cancelled")
    def test_rejection_retries_then_fails(self):
        s=Offline609Sender([type("F",(),{"frame_type":4})()],"device"); self.assertTrue(s.send_next());
        for _ in range(3): s.send_next(Reply(4,False,"reject"))
        self.assertEqual(s.result["state"],"failed")
if __name__=="__main__": unittest.main()