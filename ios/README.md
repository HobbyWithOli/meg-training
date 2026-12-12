# OGH for iPhone

A small native iPhone app that runs the OGH web app and adds real Home Screen
widgets (Habits, Steps, Calories, Protein, Fibre, Workout) and on-phone reminders.
The app loads the live site, so changes to the web app show up without rebuilding.

Built with a free Apple account, so it has to be re-installed from the Mac every
7 days (plug the phone in, press Run). Data is kept between installs.

## One-time setup on the Mac

1. Install **Xcode** from the Mac App Store and open it once.
   Xcode › Settings › Accounts › **+** › Apple ID, and sign in (your normal Apple ID is fine).
2. Install the project generator (Terminal):
   ```
   /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"   # skip if you already have Homebrew
   brew install xcodegen git
   ```
3. Get the code and make the Xcode project:
   ```
   git clone https://github.com/HobbyWithOli/meg-training.git
   cd meg-training/ios
   xcodegen
   open OGH.xcodeproj
   ```
4. In Xcode, click **OGH** at the top of the left sidebar. For **both** targets
   (OGH and OGHWidgets): **Signing & Capabilities** › Team › choose your
   **(Personal Team)**. If it says the bundle ID is taken, change `com.hobbywitholi`
   to something unique in both targets (keep `.widgets` on the end of the widget one).
5. On Meg's iPhone: Settings › Privacy & Security › **Developer Mode** › On (it restarts).
6. Plug the iPhone into the Mac, tap **Trust**, pick it at the top of Xcode, and press **Run** (▶).
7. First time only, on the iPhone: Settings › General › **VPN & Device Management** ›
   your Apple ID › **Trust**. Then open OGH.

## Moving Meg's data across

The iPhone app has its own storage, so copy the data over once:
1. In the old Home Screen OGH: Progress › Workout history › **Copy backup**.
2. In the new OGH app: Progress › Workout history › paste into the box › **Restore**.

Then Oura, reminders and widgets carry on. The old Home Screen icon and the Scriptable
widgets can be removed afterwards.

## Widgets

Long-press the Home Screen › Edit › Add Widget › search **OGH**.
- **Habits** (small, medium, large): this week's habits with their emoji and colour. Tap a habit to tick it off for today.
- **Calories**: tap the dots in the corner to flip to protein and fibre.
- **Workout**: shows the workout planned for today (set on Sunday evening), or a rest-day message. Tapping it opens straight into that workout.
- Widgets dragged on top of each other make a stack you can swipe up and down.

## Every 7 days

Plug the phone in and press **Run** in Xcode. If you forget, OGH won't open until you do;
nothing is lost.

If you regenerate the project with `xcodegen`, pick the Team again (or put your Team ID in
`project.yml` under `settings › base › DEVELOPMENT_TEAM`).
