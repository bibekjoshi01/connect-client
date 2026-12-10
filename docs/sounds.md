# Connect sounds

The Android APK bundles original synthesized PCM WAV clips in
`app/android/app/src/main/res/raw`. They work offline and total about 1.1 MB uncompressed.
`python3 scripts/generate_sounds.py` rebuilds them deterministically using the
Python standard library. No third-party recordings or audio service is used.

- Keypad: 75 ms Android DTMF tones, only when a digit is actually entered. Respect
  the app switch, Android dial-pad preference, silent/vibrate and Do Not Disturb.
- Calling: two short, low notes while an outgoing invitation is being established.
- Ringing: familiar 440/480 Hz, two seconds on/four off, only after the server
  confirms the recipient presented its incoming alert. Calling is not ringback.
- Incoming: the phone's default call ringtone, owned by the incoming notification
  channel. Do not also start an in-app ringer, which would double the sound.
- Connected/restored: one short ascending cue after verified media is active.
  Repeated snapshots and duration updates never replay it.
- Reconnecting: sparse, bounded pulses until media returns or the call ends.
- Cancelled: a short descending cue. A withdrawn/unanswered incoming invitation
  stops ringing silently; it does not chirp on the receiver's phone.
- No answer: three descending notes on the server's `no_answer` outcome. The
  existing server ringing deadline is 30 seconds. Local playback stops at that
  deadline but does not fabricate a server outcome or extend the call.
- Busy/rejected: three conventional 480/620 Hz busy pulses, half a second on/off.
- Ended: a short descending C/E-family cue. Network, permission, setup or security
  failure uses a separate low failure cue when the call actually terminates.

Call cues follow call volume and Telecom routing. Clips are played locally rather
than mixed into outgoing media, and require no microphone permission. Telecom retains audio-focus ownership
during live voice. Otherwise a transient focus request is required; denied or lost
focus stops playback. Pending player callbacks and deadline callbacks are bound
to the current playback generation. Dismissal, logout and engine restart release
players and focus. Cosmetic sound failures never change call state.

Notifications & Sounds provides separate Keypad Tones and Call Sounds switches.
Incoming ringtone/vibration remains controlled by Android. Ringtone & Vibration
opens the incoming call channel's system settings directly; no file export or
storage permission is needed. New channels use Android's symbolic default call
ringtone URI, so they follow changes to the phone's default ringtone.
On Android 11+, an untouched legacy channel using Connect's old bundled tone is
migrated to the phone default. Customized, silent, disabled or older Android
channels retain their settings. The read-only ringtone provider and old asset
remain for compatibility with those channels. Existing user choices always win.

References informing the design:

- [ITU-T E.180: technical characteristics of telephone tones](https://www.itu.int/rec/T-REC-E.180/en)
- [Android ToneGenerator, including DTMF](https://developer.android.com/reference/android/media/ToneGenerator)
- [Android audio focus and Android 15 foreground restrictions](https://developer.android.com/media/optimize/audio-focus)
- [Notification channels and user-controlled sounds](https://developer.android.com/develop/ui/compose/notifications/channels)

Host state/focus tests and APK builds do not establish perceived loudness,
Bluetooth/earpiece routing, DND behavior or background delivery on real phones.
Check those on two phones, including cancel/reject, exactly-once end cues,
30-second no answer, reconnect, lock screen, and another app taking audio focus.
