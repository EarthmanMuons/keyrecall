# Changelog

All notable changes to this package will be documented in this file.

The format is based on [Keep a Changelog][1], and this package adheres to
[Semantic Versioning][2].

[1]: https://keepachangelog.com/en/1.1.0/
[2]: https://semver.org/

## [Unreleased]

### Added

- MIDI transport forked from WhatChord: the plugin boundary, the device graph
  manager, the connection state machine with auto-reconnect and backoff, note
  and pedal state tracking, and the normalized temporal event stream. See
  FORK.md.
- The upstream tests for those providers, so the behavior is checkable here
  rather than only in WhatChord.
- `midiPreferenceStoreProvider`, the provider this package persists through,
  under `midi.` keys. It replaces the host app's `sharedPreferencesProvider`,
  which no longer lives here.

### Changed

- Require `flutter_midi_command` 1.4.0. Bluetooth instruments are asked to pair
  only when they require it, and ones that are switched off drop out of the
  device list while scanning.

### Fixed

- A Bluetooth instrument paired in the system settings reconnects after being
  turned off and on again, without restarting the app.
- A wired instrument stays connected, and can reconnect, while Bluetooth is off
  or not permitted.
- A connection check that finishes after an instrument switch no longer clears
  the newly selected instrument.
- An unanswered plugin device query is no longer treated as a disconnect.
- Reset All Controllers (CC 121) lifts the sustain pedal.
