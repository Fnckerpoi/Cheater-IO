"""Serial, offline 609 sender. Transport events are supplied by its caller."""
from copy import deepcopy
from dataclasses import dataclass
from enum import Enum
from math import isfinite
from time import monotonic
from uuid import uuid4

from ota609_transfer_plan import Frame, validate_plan


class State(Enum):
    READY = "ready"
    STARTED = "started"
    VERSIONED = "versioned"
    MANIFESTED = "manifested"
    SENDING = "sending"
    COMPLETE = "complete"
    FAILED = "failed"
    CANCELLED = "cancelled"


@dataclass(frozen=True)
class Correlation:
    session_id: str
    device_id: str
    frame_index: int
    attempt: int
    frame_type: int
    business: int = 9


@dataclass(frozen=True)
class Submission:
    correlation: Correlation
    frame: Frame


class Offline609Sender:
    def __init__(self, plan, device_id, max_retries=2, timeout=5, clock=monotonic):
        if not isinstance(device_id, str) or not device_id or type(max_retries) is not int or max_retries < 0:
            raise ValueError("invalid device or retry budget")
        if not isfinite(timeout) or timeout <= 0:
            raise ValueError("invalid timeout")
        self._plan = deepcopy(tuple(plan))
        validate_plan(self._plan)
        self._device_id = device_id
        self._session_id = str(uuid4())
        self._max_retries = max_retries
        self._timeout = timeout
        self._clock = clock
        self._state = State.READY
        self._index = self._attempt = self._sent = self._ignored = 0
        self._pending = self._failure = None
        self._submitted = False

    @property
    def terminal(self):
        return self._state in (State.COMPLETE, State.FAILED, State.CANCELLED)

    def send_next(self):
        self.poll_timeout()
        if self.terminal or self._pending is not None:
            return None
        frame = self._plan[self._index]
        self._attempt += 1
        self._sent += 1
        self._pending = Correlation(self._session_id, self._device_id, self._index,
                                    self._attempt, frame.frame_type)
        self._deadline = self._clock() + self._timeout
        self._submitted = False
        return Submission(self._pending, deepcopy(frame))

    def _matches_pending(self, correlation):
        return (type(correlation) is Correlation and correlation == self._pending
                and all(type(value) is int for value in (correlation.business, correlation.frame_index,
                                                        correlation.attempt, correlation.frame_type)))

    def host_submitted(self, correlation, accepted):
        self.poll_timeout()
        if not self._matches_pending(correlation) or self._submitted:
            return False
        if accepted is not True:
            self._fail("HOST_SUBMISSION_FAILED")
            return False
        self._submitted = True
        return True

    def receive_receipt(self, correlation, accepted):
        self.poll_timeout()
        if not self._submitted or not self._matches_pending(correlation) or type(accepted) is not bool:
            self._ignored += 1
            return False
        if not accepted:
            self._retry_or_fail("DEVICE_REJECTED")
            return True
        self._state = {4: State.STARTED, 5: State.VERSIONED,
                       6: State.MANIFESTED, 7: State.SENDING}[correlation.frame_type]
        self._clear_pending()
        self._index += 1
        self._attempt = 0
        if self._index == len(self._plan):
            self._state = State.COMPLETE
        return True

    def poll_timeout(self):
        if self._pending is not None and self._clock() >= self._deadline:
            self._retry_or_fail("TIMEOUT")

    def disconnect(self):
        if not self.terminal:
            self._fail("DISCONNECTED")

    def observe_device(self, device_id):
        if not self.terminal and device_id != self._device_id:
            self._fail("DEVICE_CHANGED")

    def cancel(self):
        if self.terminal:
            return False
        self._clear_pending()
        self._state = State.CANCELLED
        self._failure = "CANCELLED"
        return True

    def _clear_pending(self):
        self._pending = None
        self._submitted = False

    def _retry_or_fail(self, reason):
        self._clear_pending()
        if self._attempt > self._max_retries:
            self._fail(reason)

    def _fail(self, reason):
        self._clear_pending()
        self._state = State.FAILED
        self._failure = reason

    @property
    def result(self):
        return {"state": self._state.value, "sessionID": self._session_id,
                "deviceSuffix": self._device_id[-6:] if len(self._device_id) > 6 else "",
                "framesSent": self._sent, "frameCount": len(self._plan),
                "nextIndex": self._index, "ignoredReceipts": self._ignored,
                "retryCount": self._sent - self._index - int(self._attempt > 0),
                "failure": self._failure, "transferSent": self._state is State.COMPLETE,
                "authorizedForInstall": False}
