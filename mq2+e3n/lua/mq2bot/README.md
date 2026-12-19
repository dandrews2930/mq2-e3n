# MQ2Bot 2.4.11

MQ2Bot is a MacroQuest Lua script for EQEmu. It can restore a bot group, maintain your buffs, hunt selected NPCs around a camp and loot nearby corpses. Looting requires the classic LootWnd. The Advanced Loot window is unsupported.

**Updating an older copy without the button** — use `/mq2bot stop`, then `/lua stop mq2bot`. Copy the new `mq2bot` folder into `lua` and run `/lua run mq2bot`. Existing settings and rules carry over. Review **Mobs** and **Settings** before pressing **Start**. Recovery, group checks, emergency actions, the extra pull limit and rotations are off by default.

## Moonlit Keep

The new **Overview** displays your zone, camp radius, active time, vitals, target, party, inventory space and recent drops. Click the landscape to open **Camp**, the character panel to open **Readiness** or the target panel to open **Mobs**. The footer shows net cash and movement readiness. Module status and the activity log live in **Session**.

- **Main** shows rotation actions, the current request and configured cooldowns. Click the strip to open the editor. A request means the controller issued an action. It can still fail in game.
- **Loot alt** shows the current step of corpse collection. Selecting a view only changes the display. To set up a looter, follow [Looting on an alt](#looting-on-an-alt). **Auto** chooses Loot alt when Looting is enabled and Combat is off.
- In **Loot rules**, click a drop name to inspect it or choose **Keep** or **Ignore** to save an exact item rule immediately. The usual inventory and no-drop protections still apply.
- Under **Settings** choose Midnight Gold, Arcane Purple, Emerald or Bloodstone. You can hide the landscape, disable animations, collapse the sidebar or restore the classic tabs. Use **Save settings** to remember your choices for this profile.
- **HUD** opens a separate movable window with controls for the current character. Closing either window leaves the controller running. The sidebar automatically narrows when space is limited. Hover over an icon to see its name.

The artwork is drawn in ImGui. The update includes everything it needs. Older clients without the drawing API can still use the classic interface.

## Window size and opacity

Click **Corner** in the header or run `/mq2bot corner` to move the current tab into the upper right of the game window. It starts at 400 × 300 pixels. Click **Expand** or use `/mq2bot full` to restore your previous size and position. You can switch back and forth while hunting.

Both Moonlit Keep and Classic have the following controls under **Settings → Appearance**.

- **Window scale** adjusts the normal window, fonts, buttons and layout together from 40% to 125%. **100%** restores normal scale.
- **Corner scale** runs from 40% to 75%. Starting from the default dimensions, **40%** gives you 320 × 240, **50%** gives you 400 × 300 and **60%** gives you 480 × 360. Release the slider to apply the new scale. For easier reading, start at 50% and expand for detailed edits.
- **Corner position** picks any of the four corners of the game window. You can still drag the title bar to move the window and drag the edge to resize it. The normal and corner windows remember their sizes separately. Entering Corner again snaps it to your chosen corner.
- **Use Corner when inventory or bags open** is off by default. Check the box and click **Save settings** to enable it for this profile. Opening EQ's inventory or a carried bag will then temporarily move the main window to your chosen corner. Close the inventory and the last open bag to restore your previous layout. If you were already in Corner mode, you stay there. The HUD, bot orders bar and DPS meter stay in place.

With automatic Corner mode enabled, click **Expand** or use `/mq2bot full` to keep the main window expanded for the rest of that inventory session.

**Window opacity** controls the whole window. Enable **Fade when mouse leaves** to dim it after a short delay. Set **Background opacity** lower than your normal opacity. Hover over the main window to restore it. The HUD, DPS meter and bot orders bar keep their own size and visibility.

Click **Save settings** to remember your choices for this profile, including whether to open in Corner mode. **Reset size and opacity** restores the default dimensions, normal view, 100% scale, full opacity and no fade.

## Raid Timers

Open **Raid Timers** or run `/mq2bot timers`. This read-only view of [Deletar's raid timers](https://deletar.duckdns.org/raid-timers.html) works while idle, paused or hunting. It never starts a route or selects a target. The tab and [repeat routes](#repeat-routes) share the public catalog and status feeds. Status refreshes about every 20 seconds while the tab is open or a repeat route is running. Your character, route, filters and watchlist stay local.

- Search by boss, zone name, short name, expansion or NPC ID. Use **All NPCs** to include other entries in the catalog. Star a row or click **Watch** in Classic to save your current settings and pin the entry under **Watching** for this profile.
- **Up now** means the last fresh server check saw the boss alive. **Timers** shows countdowns and local times. **Next roll** may produce a placeholder. **Due now** means the time has passed and a spawn still needs confirmation.
- **Asleep** means the zone is inactive. **Other** includes events, instances, locked content and unconfirmed data. After 75 seconds without fresh status, live sightings switch to **Unknown**. The tab retries temporary errors automatically.

### Check boss drops

1. Click a **boss name** in Raid Timers. MQ2Bot requests the public zone profile from Deletar and finds the boss by NPC ID. You can be anywhere in the game, even while Boss Farm is disabled. The last three zones are cached in memory for up to ten minutes.
2. Search by item name or ID. The percentage is the chance of at least one copy per kill. A range varies with boss level. Scripted rewards may be absent from the published list.
3. Click an **item name** to open its EQ inspection window. MQ2Bot reads the local MQ2LinkDB database by item ID when available, then tries the plugin's exact-name lookup if needed. It checks both ID and name before opening the link. It leaves your plugin settings, target and loot rules alone.
4. Click **Back to timers** to return to your search and page. The star next to each boss still controls your watchlist.

If the local link is missing or mismatched, the drop list stays available. Check that MQ2LinkDB is loaded and has the item. Wait for active bot gear scans or transfers to finish before inspecting a drop.

## Camp radar

Click **Radar** in the landscape or the sidebar, open the **Radar** tab in Classic, or run `/mq2bot radar` to open Moonlit Keep directly. The radar works while the controller is idle or paused. It never targets, pulls, navigates or loots on its own.

- **Orientation.** North is up. The mint arrow shows your location and facing. A gold diamond marks camp. The bright ring shows the camp radius, and the outer rim extends another 25%. The height limit is measured from camp. Without an active camp, the map follows you and uses the Combat search radius and height.
- **Markers.** Red dots are ordinary NPCs, gold diamonds are named NPCs, green dots are listed for Hunt, gray crosses are ignored and blue squares are NPC corpses. A white ring marks your game target. The display uses MacroQuest's named flag. NPC markers do not guarantee that a mob is hostile or eligible for combat.
- **Selection.** Click a marker or use the paged nearby list to pick overlapping spawns. Hunt, Ignore and Clear immediately save the same exact-name rules used by **Mobs**. They apply to every matching name. Selecting a marker leaves your current game target alone. Hunt still respects the camp, level and other filters.
- **Estimated respawns.** Enter a duration in **Respawn (sec)** and click **Save settings**. The initial estimate is 400 seconds (6 minutes 40 seconds). Use your server's interval for this zone or enter 0 to turn estimates off. The countdown uses elapsed time since a confirmed combat kill or a matching NPC observed turning into a corpse during a hunt or while Radar is open. A disappearance alone does not count. These are estimates, and the server may choose a different time, spawn location or placeholder.
- **Scope.** Timers are local to the current zone and instance and clear on zoning or reloading. The duration setting is saved per zone in your character profile. The map scans only while visible, up to 96 nearby NPCs and 40 NPC corpses per sweep. The nearby list shows a plus sign if that limit is reached. Uncheck **Movement trail** to hide your path. Disable animations in **Settings** to remove the sweep effect.

## One-click updates

Click **Update** beside the version, or use `/mq2bot update`. On Windows, MQ2Bot checks [dandrews2930/MQ2Bot](https://github.com/dandrews2930/MQ2Bot) for changes on `main`. It needs a writable script folder and an internet connection. No sign-in, Git installation or separate updater is needed. Only click Update if you trust the code published there.

- When your files match GitHub, the header shows **Up to date** and the current session continues.
- If files differ, MQ2Bot downloads them from one commit, checks the Git file hashes and parses the Lua. It waits for combat, movement, casting and pending loot transfers to finish. You can click **Cancel update** while it waits.
- Before installing, it saves your applied settings and keeps a `.bak` copy of each replaced file. A successful install reloads the script automatically and leaves it idle. Press **Start** when ready. Starting with 1.6, MQ2Bot saves the current run before reloading. On your first upgrade from an older version, export any in-memory loot history you want to keep before clicking Update.
- Local edits to published script files can be replaced. The updater leaves extra files and the separate `config/mq2bot` folder in place. It never uploads your files. If a download fails, the current script keeps running. If you see an error, check the message in the header or dashboard before retrying.

When several clients share the same Lua folder, update on one client at a time. Other running clients need a script restart to load the changed files.

## Get started

1. Put the `mq2bot` directory directly under your MacroQuest `lua` folder. The entry point should be `lua/mq2bot/init.lua`.
2. Load MQ2Lua. For movement, load MQ2Nav with a zone mesh or use `/plugin MQ2RWarp` for warp mode. Leave other automated looters off while MQ2Bot is looting. DroidLoot is not a dependency.
3. Run `/lua run mq2bot`. Open **Looting**, turn on **Enable looting module** and leave **Loot NPC corpses** checked.
4. Set the **Corpse radius**. The default is 100 feet. You can leave Follow mode off.
5. Choose which items to take and click **Save settings**. Enable Combat separately if you want MQ2Bot to fight. Click **Start** when ready.

For a first run, turn on **Only loot items marked Keep** with an empty list. The bot will inspect nearby corpses and leave their items. Open **Recent drops**, click **Keep** beside the items you want, save, then click **Rescan corpses** to revisit those still present. Opening a corpse can collect coins automatically, depending on your server. Item rules only apply to items.

## Profiles and migration

Open **Settings** to see the active server, character, class and file location. Each combination uses a separate file in `config/mq2bot/profiles/`. The script looks for a saved class profile first. On first use it checks your existing `config/mq2bot/settings_<Server>_<Character>.lua`, then the shared `config/mq2bot/settings.lua`, then the original v0.2 configuration. These earlier files remain untouched. A roster or camp belonging to another character is excluded during migration.

Use **Save settings** to keep changes before switching characters. The new profile is written on save, including automatic saves from editing loot rules, rosters, named camps or buffs. Those saves also write other applied settings. Switching character or class saves the previous run, loads the new profile and its history, and leaves the bot idle.

## Readiness

On **Readiness**, enable only the checks you want. A hold prevents a new pull or assist. It can also cancel an approach that just became unsafe. The bot can finish its current engagement and defend against eligible attackers. See **Dashboard** or **Readiness** for the reason a pull is on hold.

| Control | Behavior |
| --- | --- |
| Wait for recovery | Start a break at or below the low mark. Each resource that triggered a break must reach its own resume mark. Initial low and resume settings are HP 60/95, mana 30/85 and endurance 20/80. Zero disables a low mark. Classes without mana skip that check. |
| Sit while recovering | While Combat is enabled, sit after looting and camp return when stationary, unmounted and out of combat. A new attacker interrupts meditation. The bot stands up after its own rest. |
| Check party before pulling | Set the minimum live party size in zone, including yourself. Optionally require everyone on the roster selected under **Bots**. Turn on automatic refill separately to replace missing bots. |
| Tank and healer | Enter first names or leave blank for the designated main tank (otherwise you) and the first available cleric, druid or shaman, including yourself. A required role with no usable reading holds pulls. Set its threshold to zero to disable it, especially when solo. |
| Hostile limit | At or above this many hostile extended targets, hold new pulls and assists. Zero disables this extra check. Add priority can still cause the bot to defend sooner. The count cannot prevent additional mobs from joining a fight. |

### Emergency response

Choose a low HP threshold and one response. **Pause** stops automation immediately. For an **Item**, **AA**, **Disc** or **Self spell**, enter the exact in-game name of an action you own. A self spell must be beneficial and memorized. Select a self-use action that works without changing your target. The bot checks for a free cursor, no blocking dialog and action readiness. A request can repeat after the retry delay while HP stays low. Potions are consumed when used.

For escapes, enable **Pause after requesting action** to prevent a new pull or camp return. The pause begins when the command is sent. Check the result in game before resuming. Set the emergency threshold lower than your usual recovery threshold.

## Automatic rotations

1. Open **Rotation** and check **Auto-build from character**. You can preview the list with the bot stopped. The scan takes a few seconds.
2. Review the actions and their conditions. Uncheck any action you want to exclude. Open **Spellbook suggestions** to see known spells you could memorize, including upgrades. **Skip** excludes a suggestion by name. **Reset exclusions** clears all exclusions for the profile.
3. Leave **Fill empty gems** off to manage your own spell bar. If you enable it, a running bot with Combat and rotation enabled can memorize suggestions between fights. It leaves occupied gems, bound buff gems and the active buff swap slot alone. Upgrades for a memorized spell are suggestions only.
4. Check **Enable rotation** and enable **Combat**. Select **Casting range, no melee** if you want to fight at range and set a distance within spell range. Check **Burns**, **Order** and **Spell mana minimum**. Click **Save settings** and **Start** when ready.

The builder uses your class and level, memorized gems, spellbook, trained skills, learned disciplines and purchased active AAs. It understands all 16 classes and reads extra class abbreviations when the inventory window exposes them. It prefers higher usable ranks and avoids repeating a discipline timer. Cooldowns affect when the bot can use an action. They do not remove learned actions from the list.

The builder favors lifetaps for shadow knights and damage over time for necromancers. It limits repeated slows and damage-over-time casts to once per target. It reserves defensive actions for low HP and follows your **Burns** setting for major cooldowns. The default mana minimum is 15% for offensive spells that cost mana. The builder skips area attacks, travel and control effects such as fear, root and mesmerize.

Skills and AAs come from supported names. If available, the builder reads extra AA names from `triune_data.lua` under the MQ config or Lua directory. Triune does not have to be running. Server-specific abilities and effects that MQ2Bot cannot classify may be missing. Use the manual editor for those.

The list refreshes when your level or spell bar changes and about every two minutes outside combat. Click **Rescan character** after training or buying an AA for an immediate scan. Settings and exclusions are saved per profile. The generated list is rebuilt in memory.

Your manual list stays separate. **Append enabled actions to manual list** copies new actions up to the 50-row limit and skips duplicates. Turn off **Auto-build from character** to edit or run the manual list. Both modes use the same order, range, delay and burn settings.

## Manual rotation editor

1. Enable **Combat**. Open **Rotation**, leave **Auto-build from character** unchecked and choose **New action**.
2. Pick **Spell** and a memorized gem, or select **Skill**, **Disc**, **AA** or **Item** and type the exact in-game name. The editor accepts names directly. Leave out slash commands. Each spell stores the gem and name so swapping gems cannot cast the wrong spell.
3. Choose **Always**, **Named** or **Burn** for that row. Set the enemy HP range, your maximum HP, minimum mana, minimum endurance and minimum number of hostiles. Set a cooldown or choose **Once per target** for openers and long effects. Click **Add action**.
4. Use **Edit**, **Up**, **Down** or **Delete** to adjust the order. The checkbox in each row enables or disables it. Click **Apply changes** to commit an edit. A rotation can contain up to 50 rows.
5. Select **Cycle** to continue through the list after each request, or **Priority** to start at the top each time. Both skip unavailable actions. In priority mode, give repeatable actions a cooldown so lower rows get a turn. The action delay starts at 750 ms.
6. **Burns** starts off. **Named** allows Burn rows on named NPCs only. **All** allows them against any eligible NPC. A row marked **Named** always requires a named NPC, independently of the burn switch.
7. Optionally select **Casting range, no melee** and set the engagement distance within the range of your spells. MQ2Nav approaches to that distance. MQ2RWarp still goes to the target. Leaving this option unchecked combines the rotation with regular melee. Enable the rotation, click **Save settings** and start when ready.

For example, put a debuff first with **Once per target**, then a damage spell with **Mana min** set to 35, then a named-only AA. To make the AA fire first on named mobs, move it to the top and choose **Priority**.

Rotation spells support offensive, beneficial self and group casts. The rotation keeps the NPC targeted. Use **Buffs** for self-targeting single buffs between fights. An area spell can hit nearby unselected mobs. The editor checks gem identity, readiness, resources and offensive spell range and line of sight. **Last check** shows why an action was skipped. Timers and single-use limits start when a command is requested, even if it fizzles or the server rejects it. Emergency actions take precedence. With verbose logging on, the dashboard records each requested action.

## Bot Auto

Open **Bot Auto** under **Party** to build an independent list of spells, disciplines and activated AAs for your EQEmu bots. Choose a recipient class, one bot or all spawned bots for each action, then enable **Bot Auto** and click **Save Bot Auto**. In combat, it runs the full list once per NPC target: MQ2Bot switches your target to yourself, sends the orders, then targets the NPC again. It works with the main controller stopped and does not start combat or make your character attack.

Quick Burn sends list entries at 250 ms intervals. EQEmu checks the bot's ability readiness when each command arrives, but does not return an acceptance result. If the AA picker does not contain a bot class's ability, use **Add an AA by ID** with that AA's EQEmu ID.

The **Burn sequence** is a separate manual queue. Add actions from the search results to **Burn**, arrange them in order, and set **Wait after (s)** on any action that needs a pause before the next one. Click **Trigger Burn**, the **Burn** button on the Orders HUD, or run `/mq2bot burn` to start the queue against your current target while you are in combat. **Require named target** is on by default. The sequence checks that the target stays the same and alive, and stops if the target changes or dies, or you change zones. For example, set a Berserker disc's wait to 40 seconds to give it time to finish before the next Berserker action is sent. You can make an in-game hotkey that runs `/mq2bot burn`.

**Quick Burn** immediately repeats the Bot Auto list, even if it has already run on that target. It also switches to your character before sending the orders, then retargets the NPC. Click **Quick Burn** beside **Burn** on the compact Orders HUD or use `/mq2bot quickburn` (also `/mq2bot quick burn`). The target must be a living NPC and you must be in combat.

## Boss Farm

Open **Boss Farm** in the sidebar or Classic tabs. The mode starts disabled. **Enable boss farming** unlocks **Start route**. The main **Start** button runs the usual controller. Loading a profile, restarting Lua or installing an update never launches a route.

### Set up your route

1. Form your bot raid. Check that the EQEmu bot commands work and that you have MQ2Nav and the hub mesh. Keep free bag space and a clear cursor. For an initial test, use one zone, one boss and leave auto-equip off.
2. Open **Travel and gear**. The defaults are **nexus**, **Nexus Wayfarer** and **Deletar's Guiding Sigil**. For another server, enter the exact NPC and item names. **Use target** reads an NPC and **Use cursor** reads the gate item. Put it back in your bags before starting.
3. Under **Route**, enter a short name and click **Add zone**, or use **Add here** for your current zone. Check the zones to visit. Click a zone name to edit its bosses, even when the zone is off. **Earlier** and **Later** reorder the highlighted zone. Unchecking a zone keeps its boss selections.
4. Enter the exact clean NPC name and click **Add boss**. In that zone you can also use **Add target** or **Scan NPCs** and pick a live entry. Named NPCs appear first with a star. Type part of a name to narrow the menu. Check the bosses you want. **Edit** reveals reordering and removal. Each list has its own **All** and **None** buttons. Edits save to the current character profile automatically. The route skips zones with no checked bosses and needs at least one checked zone with a checked boss.
5. Click **Check setup** to validate the route and gate item. Enable the mode, click **Save route**, stop normal hunting and click **Start route**. The route is saved with your character profile. Your ordinary combat, camp, follow and loot setup stays separate.

### Import or share a route

Open **Import or share a route** at the top of **Route** to fill the list from text instead of adding each boss by hand. Paste a list into the box, or click **Paste clipboard**, then choose how to apply it:

- **Add to my route** appends new zones and adds missing bosses to zones you already have. Nothing is removed.
- **Replace my route** discards the current list first. It needs a second click, and a list with no usable zones leaves your route alone.

Use the zone short name (the name in the Raid Timers catalog, such as `sebilis`) and the exact NPC name. These layouts can be mixed:

```
# one line per zone
sebilis: Trakanon, The Fabled Tolapumj
veeshan | Hoshkar; Silverwing

# or a zone on its own line with one boss per line under it
templeveeshan:
  - Vulak`Aerr
  - Aaryonar
[kael]
King Tormax
```

A lone lowercase word on a line also starts a zone, and `#` starts a comment. Imports run through the same checks as the editor, so a name the editor refuses is reported and skipped. The hub zone, duplicates, and anything past 64 zones or 64 bosses per zone are skipped and listed in the result. Hub, porter and gate item are never changed by an import. Imported zones and bosses are enabled, and the list saves automatically. **Copy my route** puts the enabled zones and bosses on the clipboard in the same layout so you can share it. Import is unavailable while a route is running.

### Travel and combat

If you're already in a selected zone, that zone goes first for this run. From elsewhere, MQ2Bot uses the sigil to reach the hub. In Nexus it targets the exact porter, navigates into speaking range, verifies the target, says the zone short name once and waits for the destination. The porter always uses Nav. Boss approaches and corpse movement use your normal Nav or Warp setting.

In each destination the script checks for players outside your raid. It skips an occupied zone and gates back when safe. A later arrival blocks new pulls. An active attacker or an item transfer can delay departure. If the cursor or a transfer needs attention, the route pauses. The hub itself can be crowded.

Boss Farm waits four seconds after zoning. It checks each selected boss in order and allows another ten seconds for late spawns if the first lookup misses. It matches the full name and accounts for underscores, spacing and different apostrophes. It skips missing bosses.

In Warp mode, the route warps to a named at most once. After getting in range it waits two seconds, summons the bots, clears the target and selects the same living NPC by ID. It verifies the target before starting your attacks and sending `^attack`. If the boss moves out of reach for more than two seconds, it tries Nav.

The route uses your rotation, readiness, emergency settings and EQEmu bot orders. It honors ignored NPCs and blacklisted areas. Normal camp limits, smart pulls, level and named filters, follow, assist, general corpse sweeps and zone-profile switching are suspended. Only selected bosses and eligible attackers are fought. Enable **Refill saved raid** with a saved plan to restore missing bots between fights.

After a boss dies, Boss Farm remembers its corpse and clears attackers on your extended target list one at a time. The status line shows how many are on aggro. If a target dies or drops aggro, the route picks the next eligible attacker. If selection repeatedly fails for three seconds, it tries another attacker and comes back to the missed one. It waits for ignored or untargetable attackers to leave aggro before returning to the boss corpse. New waves during loot preserve the drops already collected.

The route returns to the hub after the last boss in each zone. It stops after one circuit unless **Repeat route** is enabled. **Pause**, **Stop** and turning the mode off interrupt the route. Death pauses it. Check your position and cursor before resuming.

After 30 seconds idle, a running route rechecks a stalled step such as a missed port or target. It keeps your current route position and scan. Combat, gear work and the planned wait between circuits do not trigger a restart. Manual pauses, death and safety stops require your attention.

### Repeat routes

Enable **Repeat route** in **Boss Farm → Travel and gear**, then click **Save route**. The first circuit visits all selected zones as usual. Click **Show respawn schedule** during a run to see each selected boss and its countdown.

- **Wait at hub** sets the minimum rest between circuits. If no selected boss is ready, the route stays at the hub and shows the next check. It resumes automatically, visits ready zones in route order and skips bosses still on cooldown in those zones.
- **Raid Timers** matches the zone short name and full boss name, independently of your watchlist and filters. A fresh **Up** sighting can bring a boss back early. A respawn deadline or **Next roll** triggers an in-game check. A roll can produce a placeholder. All player, raid and target checks still apply.
- **Recheck if no timer** defaults to 15 minutes and accepts 1 to 120 minutes. It counts from the last kill, miss or skip for each boss without a published deadline. A known deadline still applies if the zone goes to sleep or the feed becomes unavailable.

The schedule belongs to the current run. Pausing keeps the schedule. Stopping clears it, so the next **Start route** begins with a full circuit. With the Raid Timers tab closed, pausing or stopping also suspends feed requests.

### Boss loot and empty slots

The farmer opens the classic loot window only for a confirmed NPC corpse with the engaged boss's original spawn ID. A server that changes the ID on death can cause a skipped corpse. It collects wearable drops, skips items marked **Ignore** and honors bag reserves and lore checks. Name, value and listed-only filters from regular looting do not restrict boss equipment. **Accept no-drop boss equipment** permits matching no-drop loot prompts on this route. Otherwise the usual explicit no-drop Keep rules apply.

In Warp mode the farmer warps to the verified boss corpse even when close, then waits one second after arrival before opening it. If the window fails to open, it tries up to three times, then waits 30 idle seconds before trying again. Combat suspends looting. The route handles eligible attackers, returns to the original corpse and accounts for drops already in your bags.

**Auto-equip empty raid bot slots** is a separate opt-in under **Travel and gear**. With it off, collected gear remains in your bags and no raid scan runs. With it on, the script scans owned raid bots once at the start using the English `^botlist` and `^inventorylist` responses. It carries that roster across bosses, zones and repeat circuits, matching current raid members again after zoning or respawning. Restart the route to include newly added bots.

The script records each new bag position, ranks empty slots by role and checks level, class, race, wear slots and lore. Stacks, uncertain items and unmatched drops stay in your bags. It skips a primary slot when equipping it might displace a secondary item.

**Drops checked** tracks the temporary queue for the current corpse. Each piece gets its own entry, even if several share an item ID. MQ2Bot waits for the bag slot to update and works through the queue before moving on. It keeps a piece if it cannot verify the new copy or find a compatible empty slot. A rogue primary needs a one-handed piercing weapon with positive Backstab damage. MQ2Bot may open the item's link through MQ2ItemDisplay to verify that number.

Before each `^inventorygive byname`, MQ2Bot rechecks the bag item, cursor, recipient, raid presence and empty slot. Only the recipient gets live equipment checks before and after the give. A verified handoff can free a lore restriction for another copy on the same corpse.

If a give fails or cannot be verified, MQ2Bot skips that item without sending the give again. It uses `/autoinv` if the same drop is on your cursor, waits for the cursor to clear and continues with the next item. If necessary it retries stowing the same drop every 30 seconds. An unrelated cursor item pauses the route. Leave bags, target, cursor and other inventory scanners alone during a run.

## Smart pulling

Turn on **Combat → Enable smart pulling** with Combat and auto-target enabled. Start with **Check around each NPC** at 40 ft and **Nearby NPC limit** at 0 for singles. A limit of 1 allows pairs. The check counts other targetable NPCs in three dimensions, including ignored NPCs. Proximity estimates risk and cannot predict social aggro.

MQ2Bot skips candidates over the limit and favors fewer neighbors, then distance. **Prefer named mobs** gives eligible named NPCs priority. **Require line of sight** skips hidden candidates. When approaching with MQ2Nav, a reported missing path also rules out the NPC. The script checks again for nearby NPCs on approach. Direct selections, assist results and attackers bypass the crowd check. Normal mob filters, area restrictions and camp limits still apply.

To fight at home, set an active camp and enable **Bring pulls back to camp**. MQ2Bot approaches or uses your configured ranged rotation until the chosen NPC becomes an extended-target attacker. It stops attacking, returns and waits up to 10 seconds for the NPC to get into range before resuming combat. Bot summon and attack orders wait during the pull. Bots already on the field can still act independently. Extra attackers, a failed return, a return taking over 30 seconds or no confirmed aggro within four seconds of starting an attack release the hold.

## Blacklisted areas

Open **Camp** or **Radar**, scroll to **Blacklisted areas**, enter an optional name and set the horizontal radius and height above and below the point. Use **Blacklist here**, **Blacklist target** or select a radar contact and click **Blacklist marker**. The area stays fixed when the contact moves. The table lets you disable, enable or remove entries. Changes trigger a settings save. Each character profile keeps a separate list per zone, shared across instances of that zone.

Red radar rings show enabled boundaries. Combat, loot, follow and camp returns reject destinations inside the area and direct lines that cross it at the marked height. You can leave an area you are already inside. An active camp cannot be covered. These checks do not change the underlying mesh. A curved MQ2Nav route can still enter a marked area, so leave a margin around hazards.

## Follow mode

Target a living player or a bot reported as a player or bot by MQ, then click **Navigation → Follow target**. Alternatively enter the exact name and check **Enable follow**. Set the distance from 5 to 100 feet, save settings and press **Start**. Follow works with Combat off. With Combat on, MQ2Bot can defend, assist and engage manually selected NPCs. It suspends fresh hunts, unanswered-assist fallback pulls and routine camp returns until you turn follow off.

The leader must be in the current zone and within any active camp boundaries. MQ2Bot waits if the leader disappears, dies or moves outside those limits. Disable camp for longer trips. Movement yields to combat, casts, looting and readiness holds. MQ2Nav tracks the leader without changing your target and retries after a stall. With **Use MQ2RWarp** on, you warp directly to the leader's position when the distance exceeds your setting plus three feet. **Pause** or **Stop** cancels movement.

## Mobs and adds

In **Mobs**, select an NPC, click **Use target**, then choose **Hunt** or **Ignore**. You can also type an exact name. Names are case-insensitive. To restrict pulls to your Hunt entries, enable **Hunt only listed mobs**. An empty list with that option enabled prevents engagement. Click **Save settings** to keep the rules.

- **Leveling mode** follows your level and skips NPCs more than the chosen number of levels below you. The default difference is six. The fixed level limits still apply.
- Set either level limit to zero to disable it. **Named only** requires a named NPC. **Prefer named mobs** prioritizes named NPCs among eligible fresh pulls. Otherwise the nearest eligible candidate wins.
- Ignore, level, named-only, list and camp restrictions apply even to assisted targets, selected NPCs and attackers. A Hunt rule still has to pass the other checks.
- **Prioritize attackers before new pulls** starts enabled. With auto-target on and the assist name blank, the bot finishes a fight already in melee range, then handles eligible attackers from the extended target list. An incoming attacker can interrupt an approach, looting or a camp return. Excluded attackers hold new pulls. Check extended targets if the bot keeps waiting.
- Melee uses the closer of **Melee range** and one foot inside the NPC's reported hit range. MQ2Bot checks line of sight and tries a closer Nav route when blocked. Server messages about blocked sight or being too far away can trigger a step forward and another turn toward the NPC.
- **No movement** starts at 5 seconds. The timer resets as the character moves or gets closer to the NPC. Nav has up to a minute to detour without getting closer. Progressing approaches and camp returns can take longer than a minute.
- **No HP progress** initially skips an engaged NPC after 45 seconds without a new low HP percentage. Set it to zero for fights with long immunity phases. A temporary skip lasts 60 seconds by default and applies to that spawn. Click **Clear temporary skips** to retry sooner.

## Death and resurrection

Death during a run pauses hunting, stops MQ2Bot movement and melee, and cancels pending bot orders and roster work. **Settings → Accept incoming resurrection after death** starts enabled. For up to 30 minutes following that death, MQ2Bot checks for recognized English resurrection offers for the same character and server. It can select the resurrection row after accepting an offer. It leaves bind, sacrifice, corpse return without resurrection, and unrelated prompts alone. A custom UI or other language may require a manual click. Use one resurrection handler at a time.

**Return to camp after resurrection** is off by default. Enable it under **Camp** or **Settings** before the fight, with automatic acceptance and an active camp. After accepting a recognized resurrection and selecting the resurrection row where required, MQ2Bot waits two seconds after you are alive and starts one return using Nav or Warp. This requires the same character, server, camp, zone and instance. A bind selection does not qualify. Combat, a blocked return, a timeout or **Stop** cancels the trip.

**Hunting stays paused after resurrection**, including at camp. Click **Resume** when ready. **Stop** also cancels automatic acceptance. Pausing manually does not arm the resurrection handler.

## Camp

To keep multiple locations, click **Set Camp Here**, set the radius and height, enter a name and choose **Save active camp**. This stores the current marker and both limits. Confirm an update to reuse a name. The list shows this zone and instance only. **Use** selects the location and pauses an active run so you can review it before resuming. **Remove** deletes a saved entry and leaves your current marker in place. **Clear Camp** clears the active marker while preserving the saved list.

Camp mode is optional and starts off. To hunt around a fixed spot, stand there and open **Camp**. Click **Set Camp Here**, choose **Camp radius** and **Max height difference**, then enable **Combat** and **Auto-target nearby enemies**. If you set an assist name, the bot tries that first. With auto-target enabled, an unanswered assist falls back to a local search. Clear the name to hunt directly. Click **Save settings** to remember the camp and **Start** to begin.

Ctrl-click **Combat → Target search radius** or **Camp → Camp radius** to enter a distance up to **10,000 feet**. The default stays at 100 feet. Height limits, mob filters and the separate corpse search radius still apply. The bot checks large lists of NPCs in batches so an incoming attacker can interrupt the search. The radar shows a limited number of markers even when the hunt covers a whole zone.

The default camp extends 50 feet above or below the saved position. Both limits stay fixed as you move. Camp limits replace the normal target search distances and apply to assisted targets, manual selections and attackers. If a mob leaves the area, MQ2Bot stops its chase, melee and pending bot orders. The limits apply to targets and corpses. Individual steps of a navigation path can leave the area. EQEmu bots may continue an earlier order independently.

After each fight, the bot checks for loot if enabled. Corpses must be inside both the camp boundary and the normal loot search area. The character then returns within five feet of the saved position using the selected movement mode. The bot waits and checks for respawns automatically. An attacker inside the area can interrupt the return. If a return stalls, the bot holds new pulls. Pause and resume to retry after resolving the issue.

The saved point includes the character, server, zone and instance. A mismatch blocks startup or pauses an active bot. **Set Camp Here** replaces the saved point in memory. Uncheck **Use camp** to resume normal targeting without forgetting the point. **Clear Camp** removes the point and pauses a running camp. Save again to persist changes.

## Movement and bot toggles

Find **Use MQ2RWarp** in **Navigation** and **Use EQEmu bots** in **Combat** or **Bots**. In Classic both appear above the tabs. They start off and work independently. Select **Settings → Save settings** or use `/mq2bot save` to keep your choices across restarts.

**Warp if melee stalls** starts off. For normal Nav with a fallback, load MQ2RWarp, leave **Use MQ2RWarp** off, enable **Navigation → Warp if melee stalls** and choose a **Warp delay** of 3 to 60 seconds. The default is 8 seconds. Click **Save settings**. This applies to melee only. Ranged rotations, loot and camp returns keep their usual movement.

When an approach stalls, sight stays blocked or the target's HP fails to drop, MQ2Bot can send one `/warp target` per engagement. It checks the same living NPC and your filters again before moving. An available fallback gets its full delay even with a shorter **No movement** or **No HP progress** timeout. After a warp, MQ2Bot allows three seconds to confirm a clear position close to the NPC before skipping it. Watch **Session** for the reason. On slow fights or long immunity phases, raise the delay or leave the fallback off. Setting **No HP progress** to zero disables the HP skip only.

**Use MQ2RWarp** changes movement for combat, looting, follow and camp returns. When a target is out of range, the script checks its ID and type, sends `/warp target` once and checks the distance again before attacking or looting. It requires the MQ2RWarp plugin. If the plugin is missing, the script warns you and stays in place. Nearby targets remain usable. Switch this off to use MQ2Nav. Switching modes cancels the script's own active route.

**Use EQEmu bots** works with Combat enabled. When the character engages a living NPC in melee or casting range, MQ2Bot waits half a second after a warp or approach to let the server register your position. It sends `/say ^summon all`, waits half a second and sends `/say ^attack` if the same NPC is still engaged and in range. It sends one pair per engagement. Changing targets, pausing, stopping or turning the toggle off cancels the pending attack order. Orders already received by the server are unaffected. The commands follow the [EQEmu bot cheat sheet](https://docs.eqemu.dev/server/bots/bot-cheat-sheet/). Your server must support bots and these aliases.

## Bot hotbar

Open **Bots → Orders** or run `/mq2bot bots`. Enable **Compact bar** or use `/mq2bot bar` to show only the movable buttons when the main window is closed. The recipient selector above the buttons controls Attack, Summon, Guard, Hold and Auras. Attack uses the living NPC you have targeted. Right-click Guard or Hold to clear it. You can also use **Clear guard** and **Clear hold** in Orders.

Manual buttons send a command when clicked, even if the controller is idle or automatic combat orders are disabled. They never switch your game target. Auras requests Champion's Aura followed by Bloodlust Aura with a 100 ms gap. Change either one with **Set aura 1** or **Set aura 2** in Spells.

### Make a spell, discipline or AA button

1. Open **Bots → Spells** or click **+ Key** on the bar. Choose **Both**, **Spell**, **Disc** or **AA**. Click **Find Cleaving Rage** for the Berserker example. For spells and disciplines, select a class, enter part of a name, and choose the desired rank. For AAs, leave the search blank to browse activated abilities across classes, or enter part of a name such as **Auspice of the Hunter** to narrow the list. The recipient class sets which bots receive the AA order.
2. Select the result, then check **Send to**. Choose **Berserker**, **All spawned bots** or a single bot by name. Review the generated command underneath. You can enter a shorter button label.
3. Click **Add to bar** to save the button for the active profile. This does not cast. Click the new button to send the request. Its recipient stays fixed when the top selector changes.

You can store 18 buttons. The compact bar shows six per page. **Orders** lets you reorder or remove buttons. An EQ social can run `/mq2bot key 1` to activate the first saved button. Changing the order also changes button numbers.

The spell picker reads the local `spells_us.txt` in batches and checks matches against the client's spell data. AA search lists the current character's activated AAs; it does not provide a complete catalog for other bot classes. Use **Add an AA by ID** under **Bot Auto** for a cross-class AA. AA buttons and sequence steps send `^cast aa <ID> <recipient>`; spells and disciplines use `^cast spellid <ID> <recipient>`. EQEmu can disable commanded AA casts with its `AllowCastAAs` rule. When enabled, the server checks each bot's AA rank, cooldown and ability to cast. The command status reports a request, not a successful cast.

### Hotkey cooldowns

Saved spells, disciplines and custom `^cast spellid` buttons use the client's base recast time automatically. When MQ2Bot sends an order from the compact bar, **Bots → Orders** or `/mq2bot key`, the button shows a countdown and a progress bar. Green **Ready** means that the estimated cooldown has elapsed. The server can reject a cast or apply different reuse times to individual bots.

- **Retry or clear.** Clicking again sends another order and keeps the original countdown running. Right-click the button to clear its timer without sending a command. The next use starts a fresh countdown.
- **Adjust a timer.** Open **Bots → Orders → Saved hotkeys** and click **Timer** next to a button. Enter seconds and click **Save timer**. Zero disables the timer. **Use automatic** restores the client recast. You can also set a timer for a heal preset or another custom command that has no automatic recast.
- **Switch pages or zones.** The timer stays with its saved button, including when you reorder the list. Each button tracks its own recipients. Reloading MQ2Bot or switching profiles clears active countdowns and keeps saved timer settings.

### Heal presets and custom commands

1. Open **Bots → Hotkeys** or type `/mq2bot hotkeys`. Choose **Heal thresholds** and select all spawned bots, a class or one named bot.
2. Check the heals to change. Use **80%** to set all checked types or adjust the sliders individually from 0 to 100. Unchecked types keep their current settings.
3. Review the commands. Leave the label blank for an automatic name or type your own. Click **Add to bar**. Change the percentage to **60%** and use **Save as new** to keep both buttons. **Save changes** replaces the selected button in place.
4. Press a saved button to send its orders. The compact bar and `/mq2bot key 1` use the same list. Click **Edit** in the saved command list to change a preset. Use **Orders** to reorder or remove it.

The presets send `^spellmaxthresholds` for `hotheals`, `fastheals` and `veryfastheals` in that order, 100 ms apart. For example, `^spellmaxthresholds fastheals 80 spawned` sets the maximum target HP for fast heals. Clear your self-target first. [EQEmu handles self-targeted thresholds as character settings](https://github.com/EQEmu/EQEmu/blob/master/zone/bot_commands/bot_spell_max_thresholds.cpp), so the preset stops if you target yourself. Check server feedback for accepted orders.

**Custom command** saves one literal EQEmu bot order, including its recipient if needed. To send several orders from one button, use **Sequence** below. Type the leading `^` and omit `/say`. Use letters, numbers, spaces, underscores and hyphens, up to 180 characters. Server aliases may vary. Saving a key does not issue the order. When clicked, a custom command runs as typed, using your existing game target if the command depends on it.

### Sequences for burns and long fights

A **Sequence** button sends several bot orders in the order you choose, such as a burn made of three disciplines and a group buff. Build one in either place:

- **From Spells.** Search for a spell, discipline or AA, select it, choose **Send to**, and click **Add to sequence**. Repeat for each step. Every step keeps its own recipient, so a Berserker AA can go to **Berserker** while a group buff goes to **All spawned bots**. The Hotkeys page opens the same list.
- **From Hotkeys.** Open **Bots → Hotkeys**, choose **Sequence**, and add steps by typing one `^command` (the same rules as **Custom command**) or by copying an existing saved spell, discipline, AA or custom button from the dropdown.

Use **Up**, **Down** and **Remove** to set the order. **Wait between steps** sets the gap from 100 ms to 10 seconds. Review the order list, give the button a label and click **Add to bar**. A sequence can have up to 12 steps and uses one of your 18 buttons. Create separate sequences for categories such as Quick Burn and Full Burn, then assign each to its own button or `/mq2bot key N`.

Click the button once and MQ2Bot sends each step in turn. Spell, discipline and AA steps are checked again when you click, and a sequence that contains a changed or missing ability sends nothing. The command status shows `Sent step 2 of 4`. **Bots → Orders** shows **Stop running sequence** while one is active. Only one button runs at a time. Changing your target during a sequence does not stop it, so steps that act on your target use whatever you have targeted when they are sent. Sequences have no automatic cooldown. Click **Timer** next to the button in **Orders** to add one. Bot orders report a request, not a completed cast.

AA steps use EQEmu's `^cast aa <ID>` bot order. Your own character's clickies and AAs belong in the rotation editor as **Burn** rows, not in a bot sequence.

## Raid and gear

**Bots → Raid → Live** shows six groups per page. Hover a member for available HP and mana. Choose a member to give orders or create a spell button. **Plan** holds an editable layout. Use **Capture live**, load a saved layout or start a new one. Drag between slots to swap, or select **Move** and click a destination on either page. Save a named copy with **Save layout**. Editing the plan alone never rearranges a live raid.

- **Fill missing** checks the current plan. It tracks up to six missing bots at a time and can request another spawn while an invitation is pending. Each invitation waits for the bot to appear in zone. MQ2Bot checks the live roster before the next invite. Known names come from the current owner's local EmuBot records, saved bot groups or **Add my bot**. Use only names you own. A name from an imported layout alone does not count as a bot you own.
- **Fill delay** sets the minimum gap between spawn and invite commands for both manual fill and automatic refill. The default is 150 ms. Choose 100–1,000 ms in **Plan** and click **Save speed**. Raise it if your server misses requests. **Fill missing** requires an unlocked raid. Combat, zoning, death or lost leadership stops the current job.
- **Apply groups** requires a locked raid and raid leadership. The script uses the EQ raid window to select each known bot and verifies its name before moving it. It skips players and reports full groups. Free a slot in EQ to resolve a swap between two full groups. MQ2Bot leaves the raid lock under your control.
- **Refill saved raid** watches for the end of combat even during manual fights with hunting idle and the Bots window closed. Save a layout, enable refill under **Plan** and keep MQ2Bot loaded. As raid leader, you can leave the raid locked. The script checks your saved plan against the live raid and nearby spawns. It sends `^spawn` by name for your missing, dead or away bots and leaves surviving bots in place. Unconfirmed requests get one retry. If a bot lost its raid slot, the script waits up to five minutes for you to unlock the raid and make room to invite it. MQ2Bot never changes the lock.
- Refill waits for combat and adds to clear, looting to finish, a free cursor and a quiet moment. Clear a live NPC target if it is holding the check. While hunting, MQ2Bot holds new pulls during recovery. Fresh aggro interrupts refill and triggers a new check after the fight. A running controller with **Use EQEmu bots** also checks periodically. The raid takes priority over automatic five-bot group refill.
- **Pause** suspends automatic refill. **Stop** cancels it until you click **Resume refill** in Plan, switch refill off and on, restart the controller or reload the script. Turn the checkbox off to keep it disabled across reloads. Loading another layout turns refill off.
- **Upgrades** scans your own raid bots, compares equipment and handles individual item handoffs. Live groups take precedence, including ungrouped members. An asterisk marks a planned group.

If present, the EmuBot server database in MacroQuest resources and the JSON layouts in `config/EmuBot` are read-only. **Refresh EmuBot** reloads those files. Cached gear reflects the last EmuBot scan. The optional integrations use lsqlite3 and dkjson. The hotbar and live raid view work without an EmuBot database.

## Bag upgrades

**Scan and equip makes real transfers and can replace worn gear.** This is a separate, one-time action. Boss Farm still fills empty slots only.

1. Stop Boss Farm, pause normal hunting, clear your cursor and leave bag space for returned gear. Open **Bots → Upgrades**. Use **Scan raid** once if you have no saved MQ2Bot scan, or when you want to refresh the full raid. Use **Read missing stats** to fill gaps in saved scans. Then open **Bag upgrades**.
2. Check only packs containing gear you are willing to give to your bots. No bags are allowed by default. Choices save by pack number, bag name and item ID for this character. An identical bag in the same position shares that permission. Use **Clear bag selections** to forget all permissions.
3. Click **Scan and equip**. MQ2Bot compares single wearable items from the checked bags with saved MQ2Bot scans for your raid bots currently in the zone. Unscanned bots are skipped. Only a chosen recipient gets live equipment checks before and after a give. A piercing weapon may open an item window for Backstab verification. The score estimates base stats and does not account for focus effects, procs or augments. Keep special gear in an unchecked pack.
4. Review the results. **YOU** marks items with a possible player upgrade or uncertain worn stats. They stay in your bags. To send one to the suggested bot, click its named **Give** button. **Choose bags** returns to the checklist. Each run needs a new click.

**Lore returns.** If you already own Swiftwind, for example, the scan skips replacements that would return another Swiftwind. This check includes worn items, unchecked bags and bank items visible to MacroQuest. The results show the blocked lore item. An ordinary duplicate can still be returned.

If the server cancels a trade because you already own the item the bot would return, MQ2Bot confirms the bot's equipment stayed unchanged and locates the original upgrade. It checks the next eligible bot for the same upgrade. If no bot qualifies, it keeps the upgrade in the original bag slot and continues the batch. For a **YOU** item, a different recipient requires a new click.

Leave your inventory and cursor alone during a batch. MQ2Bot rechecks the bag, cursor, owner, bot and worn slot before each exchange. After verifying the requested slot it uses `/autoinv` only for a matching returned item. Returned gear is excluded from the current run. **Stop bag upgrades** cancels further work. A give already sent cannot be undone. If a check fails, inspect your bags, bot and cursor before trying again.

## Raid gear management

Open **Bots → Upgrades**, click **Gear** on the compact bar or use `/mq2bot gear`. You can browse saved results while hunting. Pause or stop hunting before starting a scan or giving an item.

**Check your own gear first.** Put an item on your cursor. The gold **YOU** rows compare it to your live equipment, including each eligible ear, wrist or finger. They stay above the bots when you search, change pages or turn on **Upgrades only**. You can do this without a raid or a scan. These rows are read-only. Equip your own items in EQ.

**Rogue primaries** require a one-handed piercing weapon with verified positive Backstab damage. The **BS** score shows the change in Backstab damage. A replacement must improve it. Use **Read Backstab** for the cursor dagger and **Read missing stats** with an empty cursor for saved bot scans. These checks may open item windows through MQ2ItemDisplay. Unknown Backstab damage blocks the primary handoff. Fill a rogue bot's primary before giving it an offhand weapon that can go in either hand. Some servers choose the first open hand.

1. Stand still out of combat with your bots in the raid and clear the cursor. Close loot, trade and confirmation windows. Run only one bot inventory scanner at a time. The server's slot lines omit the bot's name.
2. Click **Scan raid**. MQ2Bot checks ownership with `^botlist` and requests one inventory at a time with `^inventorylist byname`. It leaves your game target alone. A complete scan replaces that bot's old record. An interrupted or overlapping reply stops the scan and keeps previous complete records.
3. Leave **Open item links for stats** checked to inspect distinct equipment links using MQ2ItemDisplay. This opens item windows and can take time on a large raid. Turn it off to collect names and empty slots first. **Read missing stats** can fill in missing numbers later. Select a bot to inspect every slot or rescan just that bot.
4. Put one item on the cursor. Use the search field for a bot name, class code, group such as G3 or slot. **Raid only** starts on. Clear it to include other saved bots. **Upgrades only** limits results to positive scores.
5. Select a bot row and review the equipped item, slot, gains and losses. Check augments, effects, paired slots and both hands yourself. Leave bag space for any returned equipment. Click **Give to [bot] / [slot]** only when you want to transfer the cursor item. The server controls the exchange.

The named button checks the item, bot, ownership and slot again, sends one `^inventorygive byname` with the requested slot and reads the inventory again to verify placement. It never automatically removes the old item or clears the cursor. If the server rejects the item, assigns another slot or cannot confirm the result, review the message and check both the bot and your cursor before trying again. Cancelling after the give was sent cannot undo a transfer.

**Stat estimates** use class, race and required level for eligibility. Each score estimates the base-stat change for the bot's class. Tanks emphasize AC and HP, healers and casters emphasize mana, and melee classes favor HP, AC and endurance. Comparable damage and delay contribute through the change in their ratio. Scores omit focus effects, procs, augments and custom server restrictions. An empty slot counts as zero only when the server explicitly reports it empty. Unscanned slots and incomplete stats can have no score.

MQ2Bot saves its own complete snapshots under `config/mq2bot/gear/` by profile. They take priority over optional EmuBot imports. A handoff needs a native scan and a live recipient in your zone. The scanner expects English responses and [EQEmu bot commands](https://docs.eqemu.dev/server/bots/bot-commands/). The [upstream inventory commands](https://github.com/EQEmu/EQEmu/blob/master/zone/bot_commands/bot_inventory.cpp) support a named bot and requested slot. Custom servers may handle placement differently. Try an inexpensive item first.

## Saved bot groups

1. On **Bots → Groups**, enter a group name and one to five existing bot first names, separated by commas. **Capture party** copies non-mercenary party members. Remove any player names before saving.
2. Click **Save group** to save the roster and current settings. Reusing a group name updates it for this character and server. MQ2Bot stores its own groups separately from EmuBot.
3. Choose a roster and click **Spawn and invite**. This works even when the controller is idle. The bot waits for downtime, issues `/say ^spawn Name` for missing bots and uses `/invite Name` when each appears. It skips grouped members, respects the group size limit and moves on after 10 seconds waiting on spawn or 5 seconds waiting on an invite.
4. For automatic refills, enable **Use EQEmu bots** and **Refill missing bots between fights**, then save. A running controller checks again a few seconds after a complete group, so a bot that dies is respawned at the next quiet moment between fights. An incomplete roster is retried after a minute. A bot that is still on the group list but no longer in the zone counts as missing. **Cancel job** stops the current attempt. Disable refill to prevent later retries.

The roster shows presence, group status and available HP. Removing a saved group leaves the current party alone. The server must already have the bots you list. Group management does not create, kick or delete bots.

## Buffs

In **Buffs**, pick a spell from the **Spell** dropdown (it lists the beneficial self, single-target and group spells in your spellbook. Use the filter box to narrow it, and **Rescan book** after learning new spells) and click **Add buff**. Enter a **Buff name** only if the effect differs from the spell name. Turn on **Maintain buffs between fights**. The list saves automatically when you add or remove a buff.

If a chosen spell is not memorized, the bot memorizes it into the **Swap gem** (the last gem unless you choose another) between fights, casts it, and then memorizes the spell that was there before. Several missing buffs share one swap, and the original spell comes back after the last one. It skips a buff when you lack the mana, when the spell is not in your spellbook, or when **Memorize missing spells** is off. If the bot is stopped or paused mid-swap it restores the original spell when it can. The **Bind to a memorized gem (advanced)** section keeps the older behavior. It always casts from that gem and never memorizes. Single-target buffs are cast on you, and maintenance checks your own effects only, so a group member missing a buff alone will not trigger a refresh.

The spell and gem must still match. After changing spell sets, review **Check gem** entries. Casts wait for downtime, an empty target and a ready spell. An unsuccessful cast has a 30-second retry delay.

## Inventory

On **Inventory**, click **Refresh bags** to search a snapshot of loose items and bag contents. Rows show the bag and slot, quantity, lore and no-drop flags, base value and current loot rule. Use **Keep**, **Ignore** or **Clear** to change future loot decisions. The rule saves automatically. The script leaves carried items in place.

Under **Settings**, optionally enable **Pause when free slots reach the reserve**. Zero waits for full bags. A reserve of two pauses with two slots left. The bot waits for pending transfers to finish. It also waits for combat to end unless **Ignore combat** is active for corpse looting. Free some space, then click **Resume**. The pause applies across modules even if the looter is disabled.

## Session tools

Open **Session** and choose a page along the top. **Summary** has live statistics and searchable loot history.

- **Live DPS** (`/mq2bot dps`) shows your damage and each group or raid member, including bots. Search a name or group, such as `G3`. In Moonlit Keep, hover over a bar for hits, best hit, melee and spells. **Compact meter** floats the top five. A fight ends after eight seconds without a hit by default. The meter counts attributed English combat messages visible to this client. Filters, distance, missing owners and server message formats can lower the totals. Run totals count active play only.
- **Alerts** (`/mq2bot alerts`) lets you turn on named NPC notifications, adjust the range up to 10,000 feet and choose a sound. The first scan includes named NPCs already nearby. MQ2Bot checks every 2.5 seconds, even when idle with Radar closed. It reports each spawn once while continuously tracking it. The named flag comes from MacroQuest.
- **Learn respawn timers** runs during active play or while viewing Radar. It pairs a confirmed death with a new spawn of the same name near its original location. Ambiguous matches and long observation gaps are skipped. After at least two consistent returns form a majority of the last seven samples, Radar marks the estimate with **L**. Until then it uses the zone interval. Enter 0 in Radar to hide countdowns. View samples or clear this zone under **Alerts**. Learned intervals persist per zone and profile. Actual spawn times and placeholders can vary.
- **History** (`/mq2bot history`) keeps the last 50 runs and the latest 500 loot decisions in `config/mq2bot/records/` for each character, server and class. Runs show their starting zone. MQ2Bot saves periodically, on pause and stop, on character changes, and before an Update reload. A forced exit can lose changes since the last checkpoint.
- **Zones** (`/mq2bot zones`) starts off. First set your usual defaults, then click **Enable switching and capture defaults**. Adjust settings for a zone and click **Save this zone**. A saved zone loads automatically on entry. Other zones use your defaults. **Use current as default** replaces those defaults. Saving settings also updates the active saved zone. Switching pauses a running bot by default. A camp for another instance is unavailable and also triggers a pause. Check camp before resuming. Item rules, saved camp lists, bots, notifications and appearance stay shared within the character profile.

## Discord alerts

Discord starts off. Open **Session → Discord** or type `/mq2bot discord`. **Webhook help** shows the setup steps in game.

1. In the Discord desktop app, open **Server Settings → Integrations → Webhooks**. If the option is missing, ask a server admin for help. See [Discord’s webhook guide](https://support.discord.com/hc/en-us/articles/228383668-Intro-to-Webhooks).
2. Create a webhook, select the destination channel, save and click **Copy Webhook URL**. Keep the URL private. Anyone with the URL can post to the channel.
3. Paste the URL into the masked field in MQ2Bot and click **Save webhook**. Click **Send test** to post one test message. Check the delivery status and confirm it appeared in the intended channel.
4. Check **Enable Discord alerts**, choose events, then **Save settings**. Alerts include your character and zone. **Death** and **Full bags** report state changes. **Rare drops** requires an exact, case-insensitive item name under **Watch item** and a verified loot. Watching an item leaves your loot rules unchanged. **Named spawns** also requires named alerts under **Alerts**.

Each server, character and class uses a Windows-encrypted `config/mq2bot-webhook-<profile>.dat` file outside the Lua folder. **Update** leaves this file alone. The URL stays out of ordinary profile saves, copied loot rules, CSV exports and logs. Save the webhook again if you change Windows accounts or PCs. **Remove webhook** deletes only this local copy. If the URL leaks, delete the webhook in Discord and create a new one. If Discord rejects a webhook, replace it and send another test. [Discord mentions](https://docs.discord.com/developers/resources/webhook) are disabled for these messages.

## Session and HUD

**Session** tracks active time, kills, named kills, deaths, skipped mobs, XP and AA gains, hourly rates, net cash, verified transfers, item quantities and base value. Kills come from recently engaged NPCs observed dead or matching slain messages. Despawns without either signal can be missed. XP is in percentage points across levels. AA includes earned points and progress toward the next one. Net cash is the change in money carried while running. Base item value is an estimate, independent of cash.

The latest 500 loot decisions are searchable by item, corpse or zone. Uncheck **Looted only** to see skips and their reasons. **Export history to CSV** saves all retained decisions, oldest first, to a timestamped `mq2bot-loot-*.csv` file in your MacroQuest config directory. Resetting totals closes the current run and keeps the history intact.

Click **HUD** at the top or use `/mq2bot hud`. The HUD stays visible when the main window closes. It shows status, time, HP, mana or endurance, target, adds, free slots and session counts. Use **Main** to reopen the full window.

## Item rules

Type an exact name and click **Keep** or **Ignore**, or use the buttons next to a recent drop. Names are case-insensitive. Search narrows the displayed rows without affecting loot decisions. **Clear** removes a rule. Recent drops shows the latest result for each of up to 50 different items in this session.

| Setting or rule | What the looter does |
| --- | --- |
| Ignore | Always leaves the item. |
| Keep | Takes the item if it passes the no-drop, lore and space checks. Skips the price and name filters. |
| Only loot items marked Keep | Leaves all unlisted items. |
| Unlisted with that option off | Takes tradeable items by default. A minimum value in platinum and a literal name fragment can narrow the selection. Both filters must pass. The value is the base item value in copper divided by 1,000. |
| No-drop items | Requires both **Allow no-drop items marked Keep** and an exact Keep rule. A confirmation must match the pending loot request. Unrecognized dialogs are left for manual review. |
| Lore or full bags | Skips a duplicate lore ID in inventory or bank. Needs a free slot of sufficient size or enough existing stack space for the drop. |

Under **Looting → Copy from another character**, pick another saved profile. **Add their rules** keeps your existing choices. **Replace my rules** asks for confirmation before replacing your list. You can include the other profile's filters. This copies loot preferences only.

Loot rule changes save automatically. Click **Save settings** after changing other filters. Rescan to check previously visited corpses after changing rules or freeing space. The bot never issues a destroy command. The dashboard counts verified item transfers, including one count per stack.

## Looting on an alt

On the alt, open **Looting** and enable **Enable looting module**, **Loot NPC corpses** and **Ignore combat**. Leave **Combat** off if the alt should only loot. Set the radius and item rules, click **Save settings**, then **Start**. The option defaults to off and saves separately for each character profile.

With **Ignore combat** on, the alt keeps checking for new NPC corpses and looting them while your main fights, even if the alt has aggro. It can change targets and turn off its own auto-attack to loot. If you also enable **Combat**, it can fight between sweeps. The usual camp boundaries, item rules, inventory reserve and death pause still apply. The server must allow the alt to loot the corpse.

## Combat and movement

- The bot checks for NPC corpses and holds new pulls and assists until the sweep finishes. By default a live NPC target, auto-attack, combat state or a hostile extended target interrupts looting. When combat ends, the bot waits briefly for the area to settle.
- The search uses a three-dimensional radius around the character at the start of the sweep. The center stays fixed as the bot visits the corpses. Independent movement or another fight can reset the center. Player corpses are excluded.
- The selected movement mode takes the character to distant corpses. MQ2Nav uses the stuck timeout on the Navigation tab. MQ2RWarp allows three seconds for arrival. If a corpse rejects the first post-warp loot request as too far away, MQ2Bot runs `#corpsefix` and retries that corpse once before moving on. A failed approach or locked corpse is skipped for 60 seconds. Completed corpses stay excluded until they disappear, a rescan, or a module restart.
- The bot waits for a free cursor and closed loot window before starting. It checks the corpse ID, works through the slots in reverse order and verifies inventory changes. On interruption it stops its own movement and closes its own loot window. If a transfer was already in flight, check the cursor or any open confirmation before resuming.
- Pausing stops bot-controlled movement and attacks. Resuming restarts enabled modules. Closing the GUI leaves the script running.

## Commands

| Command | Action |
| --- | --- |
| `/mq2bot` | Toggle the window |
| `/mq2bot start` | Start enabled modules |
| `/mq2bot pause` | Pause or resume |
| `/mq2bot stop` | Stop all active modules |
| `/mq2bot save` | Save settings and the item list |
| `/mq2bot reload` | Reload saved settings, replacing unsaved edits |
| `/mq2bot update` | Download changes from GitHub and reload MQ2Bot after installation |
| `/mq2bot update cancel` | Cancel a download or pending installation |
| `/mq2bot rescan` | Recheck corpses when safe |
| `/mq2bot follow Name` | Follow a character while running. Use `target` for the selected player or bot, or `off` to end follow. Save to keep the change. |
| `/mq2bot buffbook` | Rescan the spellbook for buff choices |
| `/mq2bot autobuild on` | Select automatic mode, enable the rotation and rescan. Combat and Start remain separate. |
| `/mq2bot autobuild scan` | Select automatic mode and rescan, leaving Enable rotation unchanged |
| `/mq2bot autobuild off` | Return to the manual list, leaving Enable rotation unchanged |
| `/mq2bot bags` | Refresh the Inventory snapshot |
| `/mq2bot hud` | Toggle the compact HUD |
| `/mq2bot corner` | Toggle Corner mode on the main window without changing tabs or automation. |
| `/mq2bot full` | Open the main window at its normal scale and size. |
| `/mq2bot bots` | Open the bot editor |
| `/mq2bot gear` | Open raid gear scans, comparisons and handoffs |
| `/mq2bot farm` | Open the Boss Farm planner. Enable the mode and use Start route to run it. |
| `/mq2bot timers` | Check Deletar raid spawns and countdowns, even with Boss Farm disabled. |
| `/mq2bot bar` | Toggle the compact bot hotbar |
| `/mq2bot key 1` | Send the first saved hotkey to its stored recipient |
| `/mq2bot hotkeys` | Create or edit heal presets and custom bot commands |
| `/mq2bot key attack` | Send a manual order to all spawned bots. Also accepts summon, guard, follow, hold, release and auras. |
| `/mq2bot radar` | Open the Moonlit Keep camp radar |
| `/mq2bot classic` | Open the original tabbed interface |
| `/mq2bot moonlit` | Open the Moonlit Keep interface |
| `/mq2bot dps` | Open the damage meter |
| `/mq2bot alerts` | Set named alerts and review learned timers |
| `/mq2bot discord` | Open webhook setup, help and alert preferences |
| `/mq2bot history` | Review saved runs |
| `/mq2bot zones` | Manage automatic zone profiles |
| `/mq2bot resetstats` | Reset active totals and rates, keeping loot history |
| `/mq2bot export` | Save retained loot history to a local CSV |
| `/mq2bot camp` | Set camp at your current position and turn on camp mode |
| `/mq2bot clearcamp` | Clear the camp and pause if actively camping |
| `/lua stop mq2bot` | Unload the script after stopping the bot |

See **Profiles and migration** above for settings locations. Importing a v0.2 shared file disables the former placeholder looting module until you enable it.

## Project layout

| File | Role |
| --- | --- |
| `init.lua`, `bot.lua`, `state.lua` | Command binding, 50 ms controller, module lifecycle and session state |
| `ui.lua`, `panels.lua`, `config.lua` | Shared editors, classic interface and settings persistence |
| `moon_shell.lua`, `moon_skin.lua`, `moon_keep.lua`, `moon_view.lua` | Moonlit Keep window, themes, landscape, live overview and HUD |
| `radar.lua`, `moon_radar.lua` | Camp and character scans, map, mob rule controls and estimated respawn timers |
| `bot_keys.lua`, `bot_desk.lua`, `bot_data.lua`, `raid_tools.lua` | Manual orders, ability search, compact hotbar, optional EmuBot imports and raid planning |
| `gear.lua`, `gear_items.lua`, `gear_view.lua`, `bag_upgrades.lua` | Raid inventory scans, role-based comparisons, allowed bags and verified handoffs |
| `boss_plan.lua`, `boss_farm.lua`, `boss_gear.lua`, `boss_view.lua`, `boss_import.lua` | Boss route editor, text import and export, travel, encounters and distribution of verified drops |
| `monitor_view.lua`, `dps.lua`, `spawn_watch.lua` | Session tools, damage, named alerts and timer learning |
| `records.lua`, `zone_profiles.lua` | History checkpoints and automatic zone settings |
| `notifications.lua`, `webhook_store.lua` | Optional Discord delivery and encrypted local storage |
| `update.lua`, `update_win.lua` | GitHub updates, asynchronous WinHTTP requests, file checks and backups |
| `readiness.lua`, `emergency.lua` | Personal and party checks, meditation, pull limits and low HP actions |
| `rotation.lua`, `combat_actions.lua` | Cycle and priority rotations, burn rules and validated requests |
| `rotation_builder.lua`, `rotation_rules.lua` | Character scans, class preferences, spell suggestions and optional empty gem filling |
| `combat.lua`, `targets.lua` | Filtering, assists, adds, stuck detection, melee and bot orders |
| `roster.lua`, `upkeep.lua` | Named groups, spawning, inviting and spell maintenance |
| `recovery.lua`, `session.lua`, `bags.lua` | Death handling, statistics, CSV export and inventory snapshots |
| `camp.lua` | Camp coordinates, area checks, respawn search and return to camp |
| `nav.lua` | Shared MQ2Nav routes and MQ2RWarp target and location commands |
| `loot.lua` | Radius search, travel, looting window and interruptions |
| `loot_items.lua` | Slot inspection, inventory checks, confirmations and transfer verification |
| `loot_rules.lua` | Keep and Ignore decisions and recent drop history |

Check your server's automation rules before use.

## References

- [MacroQuest Lua scripting documentation](https://docs.macroquest.org/lua/)
- [MacroQuest Lua events and binds](https://docs.macroquest.org/lua/events-and-binds/)
- [Persisting configuration with mq.pickle](https://docs.macroquest.org/lua/pickle/)
- [MacroQuest spawn searching](https://docs.macroquest.org/lua/getSpawns/)
- [MacroQuest spawn data type](https://docs.macroquest.org/reference/data-types/datatype-spawn/)
- [MacroQuest ImGui Lua definitions](https://github.com/macroquest/mq-definitions/blob/master/imgui/imgui.lua)
- [MacroQuest ImGui widget demo](https://github.com/macroquest/macroquest/blob/master/src/plugins/lua/lua/examples/imgui_demo/_demo_widgets.lua)
- [MQ2Nav command reference](https://github-wiki-see.page/m/brainiac/MQ2Nav/wiki/Command-Reference)
- [MQ2Nav navigate command](https://www.redguides.com/docs/projects/mq2nav/cmd-navigate/)
- [MQ2Nav Navigation TLO](https://www.redguides.com/docs/projects/mq2nav/tlo-navigation/)
