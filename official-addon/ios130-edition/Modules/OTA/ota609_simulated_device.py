"""In-memory device for exercising transport and post-transfer events."""
from copy import deepcopy
from dataclasses import dataclass

from ota609_transfer_plan import validate_plan


@dataclass(frozen=True)
class DeviceReceipt:
    correlation: object
    accepted: bool


class Simulated609Device:
    def __init__(self, expected_plan, device_id):
        self._plan = deepcopy(tuple(expected_plan))
        validate_plan(self._plan)
        self._device_id = device_id
        self._session_id = None
        self._next_index = 0
        self._installed = False
        self._rebooted = False
        self.connected = True

    def receive(self, submission):
        if not self.connected:
            raise ConnectionError("simulated device disconnected")
        ticket = submission.correlation
        index = ticket.frame_index
        session_matches = (index == 0 if self._session_id is None
                           else ticket.session_id == self._session_id)
        accepted = (ticket.business == 9 and ticket.device_id == self._device_id
                    and session_matches and 0 <= index <= self._next_index
                    and index < len(self._plan)
                    and ticket.frame_type == self._plan[index].frame_type
                    and submission.frame == self._plan[index])
        if accepted and index == self._next_index:
            if index == 0:
                self._session_id = ticket.session_id
            self._next_index += 1
        return DeviceReceipt(ticket, accepted)

    def install(self, succeeds):
        if self._next_index != len(self._plan) or not self.connected:
            raise RuntimeError("simulated transfer incomplete")
        self._installed = succeeds is True
        return self._installed

    def reboot(self):
        if not self._installed:
            raise RuntimeError("simulated install incomplete")
        self.connected = False
        self._rebooted = True

    def reconnect(self, version):
        if not self._rebooted or self.connected:
            raise RuntimeError("simulated reboot required")
        self.connected = True
        return {"sessionID": self._session_id, "deviceID": self._device_id,
                "version": version, "matchesTarget": version == self._plan[1].json["OtaVersion"]}
