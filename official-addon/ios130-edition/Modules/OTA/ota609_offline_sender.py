"""Offline-only 609 OTA sender state machine.
It consumes a verified transfer plan and never opens a device connection.
"""
from dataclasses import dataclass, field
from enum import Enum
from typing import Optional

class State(Enum):
    READY="ready"; STARTED="started"; VERSIONED="versioned"; MANIFESTED="manifested"; SENDING="sending"; COMPLETE="complete"; FAILED="failed"; CANCELLED="cancelled"

@dataclass
class Reply:
    frame_type: int
    accepted: bool = True
    reason: str = ""

@dataclass
class Session:
    plan: list
    device_id: str
    state: State = State.READY
    next_index: int = 0
    attempts: dict = field(default_factory=dict)
    sent: list = field(default_factory=list)
    failure: Optional[str] = None

class Offline609Sender:
    """Simulates the 609 business-9 sender with strict frame ordering."""
    def __init__(self, plan, device_id, max_retries=2):
        if not device_id: raise ValueError("device_id required")
        if not plan: raise ValueError("empty plan")
        self.session=Session(plan=list(plan),device_id=device_id)
        self.max_retries=max_retries

    def _expected(self):
        return {State.READY:4,State.STARTED:5,State.VERSIONED:6,State.MANIFESTED:7,State.SENDING:7}.get(self.session.state)

    def send_next(self, reply=None):
        s=self.session
        if s.state in (State.COMPLETE,State.FAILED,State.CANCELLED): return False
        if reply is not None: self._apply_reply(reply)
        if s.state == State.FAILED: return False
        if s.next_index >= len(s.plan):
            s.state=State.COMPLETE; return False
        frame=s.plan[s.next_index]
        expected=self._expected()
        if frame.frame_type != expected: return self._fail("unexpected frame order")
        key=s.next_index
        s.attempts[key]=s.attempts.get(key,0)+1
        if s.attempts[key] > self.max_retries+1: return self._fail("retry budget exceeded")
        s.sent.append(frame)
        return True

    def _apply_reply(self, reply):
        s=self.session
        if not reply.accepted:
            if s.next_index in s.attempts and s.attempts[s.next_index] <= self.max_retries: return
            self._fail(reply.reason or "device rejected frame"); return
        frame=s.plan[s.next_index] if s.next_index < len(s.plan) else None
        if frame is None or reply.frame_type != frame.frame_type: self._fail("reply frame mismatch"); return
        if frame.frame_type==4: s.state=State.STARTED
        elif frame.frame_type==5: s.state=State.VERSIONED
        elif frame.frame_type==6: s.state=State.MANIFESTED
        elif frame.frame_type==7: s.state=State.SENDING
        s.next_index += 1

    def cancel(self):
        if self.session.state in (State.COMPLETE,State.FAILED,State.CANCELLED): return False
        self.session.state=State.CANCELLED; self.session.failure="cancelled"; return True

    def disconnect(self):
        if self.session.state in (State.COMPLETE,State.FAILED,State.CANCELLED): return
        self._fail("device disconnected")

    def _fail(self, reason):
        self.session.state=State.FAILED; self.session.failure=reason; return False

    @property
    def result(self):
        s=self.session
        return {"state":s.state.value,"deviceId":s.device_id,"framesSent":len(s.sent),"nextIndex":s.next_index,"failure":s.failure,"transferSent":s.state is State.COMPLETE,"authorizedForInstall":False}
