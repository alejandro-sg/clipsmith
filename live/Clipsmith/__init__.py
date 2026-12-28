"""Clipsmith's helper inside Ableton Live. Live loads it as a control surface."""

import os

import Live
from _Framework.ControlSurface import ControlSurface

from .bridge import SOCKET, Bridge


class Clipsmith(ControlSurface):
    def __init__(self, c_instance):
        super(Clipsmith, self).__init__(c_instance)
        self._bridge = None
        try:
            self._bridge = Bridge(
                self.song, self.application, Live.Clip.MidiNoteSpecification, os.path.expanduser(SOCKET), self.log_message
            )
            self.show_message("Clipsmith is connected")
        except Exception as e:
            self.log_message("Clipsmith couldn't start: %s" % e)

    def update_display(self):  # Live calls this about ten times a second
        super(Clipsmith, self).update_display()
        if self._bridge:
            self._bridge.poll()

    def disconnect(self):
        if self._bridge:
            self._bridge.close()
        super(Clipsmith, self).disconnect()


def create_instance(c_instance):
    return Clipsmith(c_instance)
