# Enemy Swing Timer

Shows when each enemy attacking you will swing next, with a small bar on its nameplate, in **WoW Forever**.

![A boar's nameplate with a swing bar under its health bar, showing 1.5 seconds left and three combo points](screenshots/swing-bar.png)

*The time text, the blue parry mark and the combo points are optional, and start turned off.*

## Download and install

1. Go to the [latest release](https://github.com/d3r3kr1988/EnemySwingTimer/releases/latest) and download the `EnemySwingTimer` zip file listed under **Assets**.
2. Unzip it into your AddOns folder: `World of Warcraft\_forever_\Interface\AddOns`
3. Check that you end up with `AddOns\EnemySwingTimer\EnemySwingTimer.toc`.
4. Restart the game, or type `/reload` if you are updating.

## How to use it

Turn on enemy nameplates and get into a fight. Once the addon has seen an enemy swing at you and knows its speed, the bar appears and fills until the next swing is due.

To try it without a fight, target an enemy whose nameplate is showing and type `/est test`. Type it again to stop.

## Settings

Type `/est` to open the settings. The preview at the top shows your changes as you make them.

![The settings window, with a live preview at the top and the position options below it](screenshots/settings.png)

- **Position:** put the bar below, above, on, or beside the health bar, set its size, and choose what it does while the enemy is casting.
- **Appearance:** change the style, texture, colors, opacity and border.
- **Text and alerts:** show the time left, and add a color change, flash or sound just before the swing.
- **Extras:** mark where a swing could land early after an enemy parries you, or show your combo points on your target's nameplate (rogues, and druids in Cat Form).

## Good to know

- The timers are estimates. The game doesn't tell addons which enemy hit you, so swings normally count only while a single enemy is attacking you.
- **Multiple attackers**, under Extras, tries to work out which enemy swung. It's experimental, so expect occasional mistakes.
- A dimmed bar means the addon is less sure, such as when it's using a speed remembered from an earlier fight.

## Commands

| Command | What it does |
| --- | --- |
| `/est` | Open the settings |
| `/est show` or `/est hide` | Turn the bars on or off |
| `/est test` | Start or stop a looping preview on your target |
| `/est combo` | Turn combo points on or off |
| `/est marker` | Turn the parry mark on or off |
| `/est threat` | Skip enemies you have no threat on, or stop skipping them |
| `/est reset` | Forget the swing speeds it has learned |
| `/est debug` | Show a report to include when you report a problem |

## Requests and problems

Ask for a feature or report a problem [here](https://github.com/d3r3kr1988/EnemySwingTimer/issues/new/choose).
