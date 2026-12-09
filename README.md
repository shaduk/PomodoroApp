# Pomodoro

A small macOS menu-bar Pomodoro timer that notices distractions. During a
focus session it checks screenshots of your frontmost window with Apple's
on-device Apple Intelligence model. If the screen shows something like social
media, news, video, games, or shopping that isn't related to what you said you
are working on, the timer pauses and a "Back to work?" card covers at least
half the screen. The timer resumes as soon as you're back on task.

![Starting a focus session for "doing leetcode", scrolling X, and getting paused with a "Back to work?" card](docs/demo.gif)

## Privacy

- Screenshots are judged on this Mac by Apple's on-device model.
- Screenshots stay in memory; they are never saved, logged, or sent anywhere.
- Only the verdict and timing of each check are logged, never what was on screen.
- There is no account, server, or analytics.

## Requirements

- macOS 27 or later
- A Mac with Apple Intelligence turned on (Apple Silicon)
- Screen Recording permission

Without Apple Intelligence the timer still works, but screen checks are off and
the panel says why.

The source builds with the Apple Command Line Tools. A full Xcode install is
only needed to run the XCTest suite.

## How it works

- Start a session from the menu bar, optionally typing what you're working on.
  The goal lets content that's part of your task count as focused, like a
  tutorial on your topic or a store page for something you need to buy.
- Sessions follow the classic cycle: 25-minute focus, 5-minute break, and a
  15-minute long break after every fourth session. Lengths are adjustable
  under **Timer lengths**.
- During focus, the frontmost window is checked about every 5 seconds, and
  within about a second of switching apps, windows, or tabs. Screen checks
  are off during breaks.
- The model first names the kind of content on screen, without seeing your
  goal. A screen counts as a distraction only when it is social media, news,
  entertainment, gaming, or shopping, so work tools, work chat, email, and
  learning material never pause the timer. If you set a goal, a second,
  text-only question then asks whether that content relates to it, and
  related content counts as focused. News sites, social media, and forums
  count as related only when the goal itself is about that kind of content,
  like writing a newsletter or reading coding blog posts, so a Hacker News
  thread about programming still pauses a "coding" session. Without a goal,
  those kinds of content always count as distractions. Keeping the goal out
  of the screenshot request also stops goals about sensitive topics, such as
  security work, from tripping Apple's safety guardrails and turning checks
  off.
- After a possible distraction, the app checks again about 2 seconds later.
  Both checks must see a distraction before the timer pauses. While paused,
  it keeps checking about every 5 seconds, and right away when the front
  window or tab changes. A single focused result resumes the timer. A result
  is thrown away if you switch apps, windows, or tabs before it's ready, but
  not if you only scroll, so a feed you keep scrolling is still caught.
- Returning to a recently checked work screen can skip another model call.
  Within a session, the last focused and distracted verdicts can be reused
  for up to a minute if the window title and visual fingerprint still match.
- Focus time pauses while the Mac is asleep or locked.
- The panel shows today's completed sessions and focused minutes, and the last
  session's focus score.

Detection is probabilistic and judges only the frontmost window. With more
than one display, that's the window with keyboard focus, not necessarily the
one you're looking at. The app name and window title are passed to the model
alongside the screenshot. If the model declines to look at a screenshot, for
example one full of security-related text, the app judges from the app name
and window title alone, and if it declines the title too, from the site name
in it, such as "X" or "YouTube".

## Build and run

```bash
./Scripts/package-app.sh
open .build/app.noindex/Pomodoro.app
```

The app is built in a hidden `.noindex` folder that Spotlight skips, so the
build copy doesn't appear next to an installed copy in Spotlight or the Apps
view. For everyday use, install it from the DMG (see below).

On first launch, macOS asks once for Screen Recording access, which also adds
the app to **System Settings → Privacy & Security → Screen & System Audio
Recording**. After enabling it, choose **Quit & Reopen** in the panel.

## Automation

```bash
open -g "com.shadkhan.pomodoro://start?goal=Write%20the%20Q4%20report"
open -g "com.shadkhan.pomodoro://stop"
```

Any web page or app can open these URLs, so Pomodoro asks you to approve each
command before it starts or stops a session.

## Signing and packaging

Local builds are signed with a self-signed certificate that
`Scripts/local-signing-identity.sh` creates on first use, in its own keychain
(`~/Library/Keychains/pomodoro-local-signing.keychain-db`, kept off the
keychain search list; its password is stored in your login keychain). Reusing
the certificate keeps the Screen Recording permission across rebuilds.

To build an installer:

```bash
./Scripts/package-dmg.sh
```

Builds for other people must use an Apple Developer ID and be notarized:

```bash
SIGNING_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./Scripts/package-dmg.sh
```

To remove the local signing identity:

```bash
security delete-keychain ~/Library/Keychains/pomodoro-local-signing.keychain-db
security delete-generic-password -s com.shadkhan.Pomodoro.local-signing
```

## Tests

With Xcode installed:

```bash
swift test
```
