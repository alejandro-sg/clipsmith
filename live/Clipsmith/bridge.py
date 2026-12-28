"""Answers the Clipsmith app over a socket file that only this user can open. Must run on Python 3.7.

One JSON line in, one JSON line out:
  {"do": "state"}
  {"do": "send", "until": <unix time>, "name": "...", "color": 0xRRGGBB, "beats": 16, "meter": [4, 4],
   "notes": [[pitch, start, duration, velocity], ...]}
"""

import json
import math
import os
import socket
import stat
import time

SOCKET = "~/Library/Application Support/Clipsmith/live.sock"
VERSION = 1
MAX_BYTES = 1000000


class Bridge(object):
    def __init__(self, song, application, make_note, path, log):
        self._song, self._application, self._make_note = song, application, make_note
        self._path, self._log = path, log
        self._clients = {}  # socket: bytes received so far
        folder = os.path.dirname(path)
        if not os.path.isdir(folder):
            os.makedirs(folder, 0o700)
        if os.path.exists(path):  # left behind by a crash
            if not stat.S_ISSOCK(os.stat(path).st_mode):
                raise IOError("%s isn't a socket" % path)
            os.unlink(path)
        self._server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        old = os.umask(0o177)
        try:
            self._server.bind(path)
        finally:
            os.umask(old)
        self._server.listen(4)
        self._server.setblocking(False)

    def close(self):
        for client in list(self._clients):
            client.close()
        self._clients = {}
        self._server.close()
        if os.path.exists(self._path):
            os.unlink(self._path)

    def poll(self):
        """Never waits, because Live's window waits for this."""
        try:
            while True:
                client, _ = self._server.accept()
                client.setblocking(False)
                self._clients[client] = b""
        except (BlockingIOError, OSError):
            pass
        for client in list(self._clients):
            try:
                data = client.recv(65536)
                while data:
                    self._clients[client] += data
                    if b"\n" in data or len(self._clients[client]) > MAX_BYTES:
                        break
                    data = client.recv(65536)
            except BlockingIOError:
                continue
            except OSError:
                data = b""
            line = self._clients.pop(client)
            if data and len(line) <= MAX_BYTES:
                try:
                    client.sendall(json.dumps(self._answer(line)).encode("utf-8") + b"\n")
                except OSError:
                    pass
            client.close()

    def _answer(self, line):
        try:
            request = json.loads(line.decode("utf-8"))
            if request["do"] == "state":
                return self._state()
            if request["do"] == "send":
                if time.time() > request["until"]:
                    return {"error": "too late"}  # the app has already given up, and may try again
                return self._send(request)
            return {"error": "unknown request"}
        except Exception as e:
            self._log("Clipsmith: %r" % e)
            return {"error": str(e) or repr(e)}

    def _state(self):
        song = self._song()
        track = song.view.selected_track
        return {
            "version": VERSION,
            "tempo": song.tempo,
            "meter": [song.signature_numerator, song.signature_denominator],
            "track": track.name if self._usable(track) else None,
        }

    def _usable(self, track):
        """A MIDI track that takes clips. Not audio, group, return, master or frozen."""
        song = self._song()
        return track in list(song.tracks) and track.has_midi_input and not track.is_foldable and not track.is_frozen

    def _send(self, request):
        song = self._song()
        song.begin_undo_step()
        try:
            track = song.view.selected_track
            is_new = not self._usable(track)
            if is_new:
                song.create_midi_track(-1)
                track = list(song.tracks)[-1]
                track.name = request["name"].split(",")[0]
                song.view.selected_track = track
            if self._application().view.is_view_visible("Arranger"):
                place = self._to_arrangement(song, track, request)
            else:
                place = self._to_session(song, track, request)
            return {"track": track.name, "new": is_new, "place": place}
        finally:
            song.end_undo_step()

    def _fill(self, slot, request):
        slot.create_clip(float(request["beats"]))
        clip = slot.clip
        clip.name = request["name"]
        clip.color = request["color"]
        clip.signature_numerator, clip.signature_denominator = request["meter"]
        clip.add_new_notes(tuple(
            self._make_note(pitch=int(p), start_time=float(s), duration=float(d), velocity=float(v))
            for p, s, d, v in request["notes"]
        ))
        return clip

    def _to_session(self, song, track, request):
        """The selected slot if it's empty, or else the next empty one."""
        slots, scenes = list(track.clip_slots), list(song.scenes)
        first = scenes.index(song.view.selected_scene)
        free = [i for i in list(range(first, len(slots))) + list(range(first)) if not slots[i].has_clip]
        if free:
            index = free[0]
        else:
            song.create_scene(-1)
            index = len(scenes)
        self._fill(list(track.clip_slots)[index], request)
        song.view.selected_scene = list(song.scenes)[index]
        return "slot %d" % (index + 1)

    def _to_arrangement(self, song, track, request):
        """The bar at or after the playhead, moved past any clip in the way."""
        bar = 4.0 * song.signature_numerator / song.signature_denominator
        beats = float(request["beats"])

        def next_bar(beat):
            return math.ceil(beat / bar - 1e-6) * bar

        start = next_bar(song.current_song_time)
        for clip in sorted(track.arrangement_clips, key=lambda c: c.start_time):
            if clip.start_time < start + beats - 1e-6 and clip.end_time > start + 1e-6:
                start = next_bar(clip.end_time)

        # Live can only copy a clip into the Arrangement, so it's made in an empty slot first.
        empty = [s for s in track.clip_slots if not s.has_clip]
        scene = None
        if not empty:
            scene = len(song.scenes)
            song.create_scene(-1)
            empty = [list(track.clip_slots)[scene]]
        slot = empty[0]
        try:
            track.duplicate_clip_to_arrangement(self._fill(slot, request), start)
        finally:
            if slot.has_clip:
                slot.delete_clip()
            if scene is not None:
                song.delete_scene(scene)
        return "bar %d" % (round(start / bar) + 1)
