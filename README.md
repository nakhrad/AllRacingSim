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
2. Open the round or select **Driver briefing**. Review your assigned driver, car number, forecast, and session rules, then launch the session and start from BeamNG's briefing.
3. Complete the weekend and select **Advance to next round**. Use **Calendar**, **Drivers**, **Teams**, and **Penalties** to review progress. Recorded steward decisions show the driver, reason, and sanction, with lap and race time where available.

Practice and qualifying start in the pits. Follow the **50 km/h** limit and pit-exit signals. Races begin with an **80 km/h** formation lap. Enter pit lane for the mandatory four-tire change and driver handover between **25:00 and 35:00** in the full format, or **7:30 and 10:30** in the short format. The built-in rules use a simplified GT Sprint format. [2026 GT World Challenge Europe sporting regulations](https://europeregs.sporting.gt-world-challenge.com/assets/2026GTWCSportingRegulations.pdf)

At Hirochi, live AI uses assigned outdoor pit boxes. Race control handles yellow and red flags, safety-car deployment and return, and penalties for incidents such as track limits, prohibited passes, and pit violations. The safety car waits in its own pit-lane bay between deployments.

Use **Pause → Mods → AllRacingSim** to request recovery, watch another car, or retire and simulate the remaining session. Add **AllRacingSim Weekend Timing** from **UI Apps** for live timing and on-screen race engineer calls about flags, pit windows, and recovery. Light and moderate damage take time to repair in the pit box. After a tow, a car can rejoin an open practice session if it is repaired and cleared. A direct tow ends qualifying or the race for that car.

After the chequered flag, return to your box, use **Auto-return to pits**, or choose **Save results and return**. The paddock opens your driver debrief with classification, lap times, and steward decisions. Select a completed session on the weekend screen to reopen its debrief. Results and progress save after each resolved session. If you leave during an unresolved session, you can restart it when you return.

## Create your own racing series

1. Open **Creator** and choose a single event or a tournament. Editable presets cover open-wheel, stock car, endurance, rally sprint, and GT racing.
2. Set the dates, layouts, and two to four entries. Use **Choose vehicle** to select configurations from BeamNG’s pictured vehicle browser. Each entry has its own team, car number, and driver names.
3. Adjust session lengths, starting procedures, grid order, pit-stop requirements, classification thresholds, and points. **Sporting rules** controls flags, safety cars, track limits, pit violations, and recovery. Individual sessions can override the applicable rules.
4. Select **Save event** to run it on its own, or **Add to shared calendar** to run it alongside other championships.

In **Series**, use **Advance calendar** to simulate each AI round due on the next scheduled date. If your default driving series or a guest contract has a round that day, choose **Open round** to drive it or **Simulate round** to finish it before advancing. Each championship keeps its own roster, round results, and driver and team standings. Under **Edit series name and division**, choose a **Parent series** to group a championship as a lower division.

### Driver careers and seasons

Open **Series → Driver career** to browse profiles and book a seat, or select **Book guest drive** on a championship's next free round. Choose a team's first seat to drive its car. A contract covers one round or the remaining rounds of a season. Guest drives keep your default series selected. Book before the calendar simulates the round. New bookings check for conflicts across series from Monday to Sunday.

Select a driver to end a signed deal or release them from their regular seat. Opened weekends keep their lineups and past results. Ending a guest deal restores the regular driver for future rounds. Releasing a regular driver brings in a reserve until a replacement signs, and the released driver remains available to sign elsewhere.

Driver profiles carry results across series and seasons. Measured pace compares drivers who set live times in the same session. Lap consistency uses recorded valid laps, and clean-session rate uses recorded steward decisions. The profile separates those measurements from the stable AI traits used for simulated pace, consistency, wet-weather ability and reliability.

Once a series finishes, schedule its next season. The calendar carries forward its round spacing and the same drivers remain available. Earlier seasons keep their own calendars, results and standings. New contracts can be signed for the next season.

### Driver market

Open **Series → Driver market** to review offers and set team goals. Teams use finishing targets, discipline experience, pace, consistency, and clean driving to evaluate a seat. Performance reviews start after three rounds with results for that driver. A first missed review brings a warning, and continued misses can lead to dismissal. Player offers show the evidence for the approach and can be accepted or declined. AI teams make their own decisions. Complete a round to trigger reviews and guest approaches for available race weeks.

Use **Contact team** to ask about a guest drive or a season seat. A team that finds you suitable replies with an offer under **Your offers**. Teams can also hire AI drivers as guests outside their regular series, including co-driver seats at endurance events.

Schedule the next season to open preseason negotiations at known dates. Teams can retain successful drivers or sign replacements. In-season openings can be filled while the regular preseason window is closed. Use the market switch to pause automatic decisions and keep managing contracts manually.

Contracts specify a salary in career credits per completed contracted round. Team budgets cover committed pay and buyouts. Ending a contract early can require a buyout for the remaining term. The career balance shows earned salary, compensation and buyouts across seasons.

### Tournament templates and sporting rules

In **Creator → Discipline**, pick a feeder or top-level template, then check its calendar, vehicles, and session settings. These are editable game tournaments with original names and a two-to-four-car field. Use the vehicle picker for an installed kart, open-wheeler, stock car, or rally build. The template's regulations link and scope note explain its reference and gaps.

| Discipline | Starter formats | Rules still to implement |
| --- | --- | --- |
| Karting | Junior, senior, gearbox. Timed qualifying, distance heats and finals, previous-finish grid, rolling or standing start, separate heat and final points. | Group heats, cumulative seeding, SLOW neutralization, kart-specific starting corridors and front-fairing decisions. [FIA Karting rules](https://www.fiakarting.com/sites/default/files/2026-02/4.2_Pr%C3%A9pa%20PS2026.pdf) |
| GT | Club, GT4 sprint, GT3 sprint and endurance. Leading-car rolling starts, two qualifiers and 25–35 minute service windows in the one-hour sprint formats. | Class and driver ratings, driver-only handovers, minimum pit-stop durations and race-specific steward decisions. [GT4 regulations](https://www.gt4europeanseries.com/about/regulations), [GT3 sporting rules](https://europeregs.sporting.gt-world-challenge.com/assets/2026GTWCSportingRegulations.pdf) |
| Endurance | Prototype trophy, continental and world. Two-, four- and six-hour races with pole pace hold, a 60 km/h pit limit and pole points. | Multiclass results, Hyperpole, driver stints, fuel and energy rules, safety-car pit closures and pass-arounds. [Continental rules](https://www.europeanlemansseries.com/en/page/regulations-2), [World endurance rules](https://api.fia.com/system/files/documents/2026_fia_world_endurance_championship_sporting_regulations_clean_v1.2wmsc.pdf) |
| Formula | Entry, regional, international, premier and Grand Prix. Standing starts, sprint reversal, separate sprint points, timed races with an extra lap where applicable, and distance/time targets. | Full grids, knockout qualifying, compound rules, venue exceptions, shortened-race points, and event-specific restart decisions. [Formula regional rules](https://www.fia.com/system/files/documents/2026_fia_frec_sporting_regulations_v2_clean.pdf), [Grand Prix rules](https://www.fia.com/system/files/documents/fia_2026_f1_regulations_-_section_b_sporting_-_iss_06_-_2026-04-28.pdf) |
| Stock car | Regional, trucks, national and cup. Pace-car rolling starts, editable track-specific lap counts and national finish points. | Stage cautions and scoring, restart zones and lane choice, overtime, points for retirees, postseason reseeding. [National series points](https://www.nascar.com/news-media/2026/01/12/nascar-returns-to-chase-championship-format-for-2026/) |
| Rally | Club through premier. Shakedown and one solo timed run per scored stage. Round points use the total of completed stages. | Start intervals, time controls, red-flag assigned times, service parks, rejoining after missed stages and bonus points. [FIA Rally rules](https://www.fia.com/system/files/documents/wrc_2026_sr_version_13_january_2026.pdf) |
| Rally raid | Production, side-by-side, lightweight and prototype marathon. Prologue excluded from the aggregate; standard and marathon points tables. | Navigation and waypoint penalties, liaison timing, neutralization zones, prologue seeding and stage restart penalties. The templates organize vehicle classes as an optional game progression. [FIA Rally-Raid rules](https://www.fia.com/system/files/documents/260623_2026_cross-country_rally_sporting_regulations.pdf) |

Circuit templates use the mod's existing track-limits, pit, flag and race-control rules where the layout supports them. Confirmed cuts invalidate timed laps and use the configured race penalty. The timing app reports unavailable track limits on routes without usable navigation geometry. For rally or raid, select a point-to-point layout for the round or for each stage. Set the stage length to scale AI times. Stage points are awarded once from the overall result, and crews need a valid time on every scored stage to classify.

### Race starts

Set **Start procedure** and **Formation lap** separately for each race in the Creator. A standing start with a formation lap brings the cars back to their grid slots. Drive into your marked box and stop to start the countdown once the field is ready. The AI drives into its own boxes. A rolling start with a formation lap goes green at the end of the lap. With the lap switched off, a standing start launches from the grid and a rolling start goes green on the first approach to the line. Race time and scored laps begin at green. Use Hirochi Short Course or a compatible AI circuit with a captured grid for the two additional start procedures.

Choose one to five formation laps per race. **Stay in pits** lets the pole sitter lead. **Lead from pit lane** releases the field behind the car after it leaves its bay. **Custom reconnaissance lap** adds a solo lap while the grid waits. The mapped car uses Hirochi Short and returns through pit entry before the start. The pole sitter leads on circuits without a mapped route.

**Lead from the front of the grid** stages the car ahead of pole for a wet-style start. The field follows at pit-lane speed until it passes the pole position. When the car switches its warning lights off, the pole sitter sets the pace. Choose a standing start to return everyone to the grid or **Single-file safety car release** to hold order until each driver crosses the line. Each safety-car formation lap beyond the first deducts one lap from a lap-counted race. The Formula preset defaults to a regular pole-led formation lap and a standing start. [FIA Sporting Regulations B5.6 and B5.10](https://www.fia.com/system/files/documents/fia_2026_f1_regulations_-_section_b_sporting_-_iss_06_-_2026-04-28.pdf#page=40)

**GT pace build-up** slows the leading car to 50 km/h before pit entry. On a suitable final straight, AI aims for two columns and the timing app shows your row and side. Once the leading car enters the pits, the pole sitter can gradually build speed up to 110 km/h before green. [GT World Challenge Europe Sporting Regulations 38.7](https://europeregs.sporting.gt-world-challenge.com/assets/2026GTWCSportingRegulations.pdf#page=63)

**Endurance pace hold** keeps the pole sitter at the handover pace until green and holds the order until each car reaches the line. **Green at the line** uses the basic rolling release. [FIA WEC Sporting Regulations 11.2.1](https://api.fia.com/system/files/documents/2026_fia_world_endurance_championship_sporting_regulations_clean_v1.2wmsc.pdf#page=35)

Enable **AI tire warm-up** to allow short acceleration bursts on supported slick tires in dry conditions at Hirochi Short. Drivers need a straight section and clear space. They hold off near the grid and line up early for their assigned slots on a standing start.

### Race length

Choose **Timed**, **Lap count**, or **Minimum distance** per race. Enter 60 minutes for a one-hour race, or a smaller number for a shorter race. For minimum distance, the Creator calculates the first whole lap count that exceeds the entered distance for each round. A 305 km target on Hirochi Short's measured 2.196 km route gives 139 laps. For community circuits that lack a length, enter the lap length in the round. Lap and distance races can also have a time limit. When enabled, the chequered flag comes at the first applicable leader crossing. [2026 FIA sporting regulations, race distance](https://www.fia.com/system/files/documents/fia_2026_f1_regulations_-_section_b_sporting_-_iss_06_-_2026-04-28.pdf#page=23)

### Weather

Dated rounds use the season and the venue’s climate to roll weather for each session. Undated Creator events use the venue’s year-round averages. The forecast stays consistent when you reopen the round, and completed sessions retain their weather in the results.

In the Creator, leave **Weather** on **Season and location**, or set **Clear**, **Cloudy**, **Rain**, or **Snow**. You can also override the air temperature and wind speed or choose a climate and hemisphere for a community map. Live sessions apply precipitation visuals, temperature, and wind. Rain and snow leave the live road surface unchanged and affect pace in simulated sessions.

### Track layouts

Hirochi Short Course supports the full mapped pit lane, safety-car route, and recovery system. On other maps, use a compatible installed time trial for timed sessions or an AI race with numbered starting slots for grid races. You can choose different timed and race layouts for the same round.

To record your own layout, open **Creator → Track layouts**, select a map, and choose **Go to map**. In Freeroam, open **Pause → Mods → AllRacingSim** at each location you want to capture. Record the start and checkpoints in driving order. You can also mark pit entry, exit, lane guide points, and service boxes. Recorded layouts can run timed sessions and export a BeamNG Race/Path file. Their pit markers describe where service would take place. Live pit routing and safety-car operation still require track-specific integration.

To move the starting grid on an existing race route, choose **Starting grid only** in **Track layouts**. Park facing the race direction and capture each slot in grid order, with pole position first. Save the layout and choose it under **Starting grid layout** for a round on the same map. Record enough slots for the full field. The selected AI race supplies the checkpoints and racing route.

## Build from source

Run the packager from the project root with **Python 3.9 or later**.

```sh
python3 tools/package.py
```

The packager uses the Python standard library and writes `dist/AllRacingSim.zip`. Copy the ZIP into your BeamNG user folder to test it.

The project version lives in [VERSION](VERSION) and uses tags such as `v0.2.0`. Push to `main` with a new version to publish `AllRacingSim.zip` through GitHub Actions. The AllRacingSim menu shows the same version as the release tag. Pushes that reuse a published version leave its release and ZIP intact. [GitHub releases](https://github.com/nakhrad/AllRacingSim/releases)

| Path | Contents |
| --- | --- |
| [`mod/lua/`](mod/lua/) | Game and vehicle Lua extensions for sessions, race control, simulation, and saves |
| [`mod/ui/`](mod/ui/) | In-game Vue menus and timing apps |
| [`mod/gameplay/missions/`](mod/gameplay/missions/) | Built-in BeamNG event definitions |
| [`tools/package.py`](tools/package.py) | ZIP packager |

On native Linux, AllRacingSim stores its results and settings under `settings/allracingsim/` in the BeamNG user folder. The standalone weekend, built-in championship, Creator library, and shared calendar have separate save files.

## Project status

The current focus is the driver career and custom championship tools. Team principal, race engineer, race director, and steward are planned playable roles. The Creator presets are editable starting points for different disciplines, with selected sporting rules implemented today.

## License

AllRacingSim's original code and files are open source under the [Zero-Clause BSD license](LICENSE). Anyone can use, modify, redistribute, or sell them, with or without attribution. BeamNG.drive and separately installed community content follow their own licenses.
