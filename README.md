# AllRacingSim

AllRacingSim is an unofficial racing career mod for BeamNG.drive. Drive a full race weekend, follow a season with persistent teams and results, or build your own championship and run it alongside other series on a shared calendar.

The built-in GT Sprint championship uses the stock Civetta Scintilla Race (Sequential) at Hirochi Raceway’s Short Course. The Creator supports stock and installed community cars and compatible track layouts.

## Install and play

The mod was tested with **BeamNG.drive 0.40.6** through Steam on native Fedora. The built-in events use stock game content.

1. Download [AllRacingSim.zip](https://github.com/nakhrad/AllRacingSim/releases/latest/download/AllRacingSim.zip) from the latest GitHub release, or [build it from source](#build-from-source).
2. Copy the ZIP, still zipped, into the `mods` directory in your BeamNG user folder. On native Linux, the default is `~/.local/share/BeamNG/BeamNG.drive/current/mods/`. [BeamNG user folder guide](https://documentation.beamng.com/support/userfolder/)
3. Launch BeamNG normally and open **More → AllRacingSim** from the main menu.

| Menu | Start here to |
| --- | --- |
| **Single events** | Run a time trial, practice tire and pit management, compare times against simulated rivals, or race a live AI grid in the GT Club Race. |
| **Standalone weekend** | Run a full or short GT Sprint weekend with practice, qualifying, and two races. |
| **Championship** | Drive the built-in ten-round GT Sprint season with the same four teams throughout the year. |
| **Creator** | Build a single event, a tournament, or a series with your own entries, layouts, and rules. |
| **Series** | Advance the shared calendar, drive one series, and follow the others’ simulated results. |

## Drive a GT Sprint season

1. Open **Championship**, choose a full or short format, and select **Create championship**.
2. Select **Start Free Practice 1** when it appears, or open the round and start it from the weekend screen. Start each session through its BeamNG briefing.
3. Complete the weekend and select **Advance to next round**. Use **Calendar**, **Drivers**, **Teams**, and **Penalties** to review progress. Recorded steward decisions show the driver, reason, and sanction, with lap and race time where available.

Practice and qualifying start in the pits. Follow the **50 km/h** limit and pit-exit signals. Races begin with an **80 km/h** formation lap. Enter pit lane for the mandatory four-tire change and driver handover between **25:00 and 35:00** in the full format, or **7:30 and 10:30** in the short format. The built-in rules use a simplified GT Sprint format. [2026 GT World Challenge Europe sporting regulations](https://europeregs.sporting.gt-world-challenge.com/assets/2026GTWCSportingRegulations.pdf)

At Hirochi, live AI uses assigned outdoor pit boxes. Race control handles yellow and red flags, safety-car deployment and return, and penalties for incidents such as track limits, prohibited passes, and pit violations. The safety car waits in its own pit-lane bay between deployments.

Use **Pause → Mods → AllRacingSim** to request recovery, watch another car, or retire and simulate the remaining session. Add **AllRacingSim Weekend Timing** from **UI Apps** for live timing, flags, and recovery information. Light and moderate damage take time to repair in the pit box. After a tow, a car can rejoin an open practice session if it is repaired and cleared. A direct tow ends qualifying or the race for that car.

After the chequered flag, return to your box, use **Auto-return to pits**, or choose **Save results and return**. Results and progress save after each resolved session. If you leave during an unresolved session, you can restart it when you return.

## Create your own racing series

1. Open **Creator** and choose a single event or a tournament. Editable presets cover open-wheel, stock car, endurance, rally sprint, and GT racing.
2. Set the dates, layouts, and two to four entries. Use **Choose vehicle** to select configurations from BeamNG’s pictured vehicle browser. Each entry has its own team, car number, and driver names.
3. Adjust session lengths, starting procedures, grid order, pit-stop requirements, classification thresholds, and points. **Sporting rules** controls flags, safety cars, track limits, pit violations, and recovery. Individual sessions can override the applicable rules.
4. Select **Save event** to run it on its own, or **Add to shared calendar** to run it alongside other championships.

In **Series**, use **Advance calendar** to simulate each AI round due on the next scheduled date. If your selection under **Drive in** has a round that day, choose **Open round** to drive it or **Simulate round** to finish it before advancing. Each championship keeps its own roster, round results, and driver and team standings. Under **Edit series name and division**, choose a **Parent series** to group a championship as a lower division.

### Weather

Dated rounds use the season and the venue’s climate to roll weather for each session. Undated Creator events use the venue’s year-round averages. The forecast stays consistent when you reopen the round, and completed sessions retain their weather in the results.

In the Creator, leave **Weather** on **Season and location**, or set **Clear**, **Cloudy**, **Rain**, or **Snow**. You can also override the air temperature and wind speed or choose a climate and hemisphere for a community map. Live sessions apply precipitation visuals, temperature, and wind. Rain and snow leave the live road surface unchanged and affect pace in simulated sessions.

### Track layouts

Hirochi Short Course supports the full mapped pit lane, safety-car route, and recovery system. On other maps, use a compatible installed time trial for timed sessions or an AI race with numbered starting slots for grid races. You can choose different timed and race layouts for the same round.

To record your own layout, open **Creator → Track layouts**, select a map, and choose **Go to map**. In Freeroam, open **Pause → Mods → AllRacingSim** at each location you want to capture. Record the start and checkpoints in driving order. You can also mark pit entry, exit, lane guide points, and service boxes. Recorded layouts can run timed sessions and export a BeamNG Race/Path file. Their pit markers describe where service would take place. Live pit routing and safety-car operation still require track-specific integration.

## Build from source

Run the packager from the project root with **Python 3.9 or later**.

```sh
python3 tools/package.py
```

The packager uses the Python standard library and writes `dist/AllRacingSim.zip`. Copy the ZIP into your BeamNG user folder to test it.

The project version lives in [VERSION](VERSION). Update it when changing the major, minor, or patch version. GitHub Actions attaches the ZIP to a release on each push to `main` and adds its run number to the version, for example `v0.1.0+build.2`. The ZIP keeps the name `AllRacingSim.zip`, and the AllRacingSim menu shows the installed version. [GitHub releases](https://github.com/nakhrad/AllRacingSim/releases)

| Path | Contents |
| --- | --- |
| [`mod/lua/`](mod/lua/) | Game and vehicle Lua extensions for sessions, race control, simulation, and saves |
| [`mod/ui/`](mod/ui/) | In-game Vue menus and timing apps |
| [`mod/gameplay/missions/`](mod/gameplay/missions/) | Built-in BeamNG event definitions |
| [`tools/package.py`](tools/package.py) | ZIP packager |

On native Linux, AllRacingSim stores its results and settings under `settings/allracingsim/` in the BeamNG user folder. The standalone weekend, built-in championship, Creator library, and shared calendar have separate save files.

## Project status

The current focus is the driver career and custom championship tools. Team principal, race engineer, race director, and steward are planned playable roles. The Creator presets are editable starting points for different disciplines, with selected sporting rules implemented today.
