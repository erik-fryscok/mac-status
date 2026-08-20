# Mac Status

Mac Status is a native macOS menu bar app for the local services that matter during a workday:

- Obsidian daily-note reminder
- Cloudflare WARP
- Local AI Lab

It has no Dock icon or primary window. Click its menu bar symbol to see current state, act on a service, refresh immediately, or manage launch at login.

## Requirements

- macOS 14 or newer
- Full Xcode installed at `/Applications/Xcode.app` (the scripts set `DEVELOPER_DIR` explicitly, so the active Command Line Tools selection does not matter)
- Existing local integrations:
  - Obsidian reminder LaunchAgent: `com.erik.obsidian-daily-note-reminder`
  - WARP CLI at `/usr/local/bin/warp-cli`
  - Local AI Lab at `/Users/erik/Developer/local-ai-lab/scripts/lab`

Missing integrations are shown as unavailable in the menu instead of crashing the app.

## Build, test, and install

```sh
make build
make test
make install
```

`make install` builds a signed Release app, replaces `~/Applications/Mac Status.app`, verifies its signature, and launches it. The first app launch attempts to enable launch at login. If macOS requires approval, use **Approve in Login Items Settings** in the popover.

To use another Xcode installation:

```sh
DEVELOPER_DIR=/path/to/Xcode.app/Contents/Developer make install
```

## Integration behavior

### Obsidian

The app reads the existing disabled marker at `~/Library/Application Support/com.erik.obsidian-daily-note-reminder/disabled` and checks the LaunchAgent with `launchctl print`. Turning reminders on removes that marker and kickstarts the existing agent; turning them off writes the marker. The reminder schedule and notification behavior remain owned by the current helper script.

### WARP

The app calls `warp-cli status`, `connect`, `disconnect`, and `access-reauth` directly. A successful connection change is written to `~/.config/warp-state/desired` only after WARP reaches the requested state, keeping the existing desired-state enforcer in sync.

### Local AI Lab

The app reads structured status with:

```sh
/usr/bin/python3 /Users/erik/Developer/local-ai-lab/scripts/lab status --format json
```

It delegates loading the coding model, unloading the active generation model, and auto-idle changes to the same `scripts/lab` control plane. This preserves the lab’s existing one-generation-model memory policy.

## Troubleshooting

- **WARP unavailable:** confirm `/usr/local/bin/warp-cli` exists and can run `warp-cli status`.
- **Obsidian says enabled but agent not loaded:** inspect it with `launchctl print gui/$(id -u)/com.erik.obsidian-daily-note-reminder`.
- **Local AI unavailable:** run `/usr/bin/python3 /Users/erik/Developer/local-ai-lab/scripts/lab status --format json` in Terminal. The app displays the command error without changing model state.
- **Launch at login needs approval:** open the app popover and select **Approve in Login Items Settings**.

## Uninstall

Turn off **Launch at login** in the app, quit it, then remove `~/Applications/Mac Status.app`. This does not alter Obsidian, WARP, Local AI Lab, or their LaunchAgents.
