# Boss Bounties

Every Boss Blind in Balatro pays its own bounty. Beat the boss, and Cash Out opens a small pack holding that boss's reward.

## What it does

Each boss always pays the same bounty, so the boss you face is also the reward you're playing for. Bounties stack: beat the same boss twice and you get its bounty twice.

| Boss | Bounty |
|---|---|
| The Hook | Choose up to 2 cards from your deck and destroy them |
| The Club | Every Club in your deck gains +20 Chips, permanently |
| The Goad | Every Spade in your deck gains +20 Chips, permanently |
| The Head | Every Heart in your deck gains +20 Chips, permanently |
| The Window | Every Diamond in your deck gains +20 Chips, permanently |
| The Manacle | +1 hand size |
| The Psychic | +1 card slot in the shop |
| The Pillar | Every card you played against The Pillar gains +20 Chips, permanently |
| The House | A free Mega Standard Pack |
| The Wall | Every later blind needs 10% fewer chips (repeats multiply) |
| The Wheel | A Negative Oops! All 6s |
| The Arm | In the next blind you play, every hand you play gains +1 level |
| The Fish | A free Mega Arcana Pack |
| The Water | +1 discard, permanently |
| The Mouth | The hand type you played gains +2 levels |
| The Needle | +1 hand, permanently |
| The Flint | Choose a poker hand: double its level and its current Chips and Mult |
| The Mark | Every Jack, Queen and King in your deck gains +2 Mult, permanently |
| The Tooth | Get back double the money The Tooth took from you |
| The Eye | +1 level to every poker hand |
| The Plant | Every Jack, Queen and King in your deck gains +20 Chips, permanently |
| The Serpent | Add 3 cards to your deck, and choose each one's Enhancement |
| The Ox | +$5 maximum interest per round (interest cap +$25) |
| Amber Acorn | Duplicate a Joker you choose |
| Cerulean Bell | Choose a card and make 3 copies of it |
| Crimson Heart | Make a Joker you choose Negative |
| Verdant Leaf | +1 Joker slot |
| Violet Vessel | A Negative The Soul, and the Legendary it makes is Negative too |

## How it plays

- **The bounty pack opens at Cash Out**, before the shop. The Cash Out button turns red and says "+ Bounty" when one is waiting. Take the card to apply it, or Skip to give it up.
- **Choosing screens.** The Hook, Cerulean Bell, The Flint and The Serpent open a screen when you press Use. Back closes it without spending the bounty.
- **Amber Acorn and Crimson Heart** act on the Joker you have highlighted: click a Joker, then press Use. Amber Acorn needs a free Joker slot, and its copy is never Negative.
- **The Serpent's 3 cards** get a random rank and suit when you beat it. The screen shows each card before you pick its Enhancement.
- **Violet Vessel's Soul** can be used with a full Joker row. A copy of it (for example from Perkeo) is a normal Negative The Soul.
- **Deck-wide bounties** (the suits, The Mark, The Plant) apply to the cards you own when you take them. Suits go by the card's printed suit and faces by rank, so Wild Cards, Smeared Joker and Pareidolia don't stretch them. Stone Cards are skipped.
- **The Arm's levels** skip any hand the next boss debuffs.
- **Disabled bosses still pay.** If Chicot or Luchador disabled the boss, The Mouth levels the last hand you played, The Tooth pays double what it took ($0 if nothing), and The Pillar still pays for the cards you played.
- **Mr. Bones saving you on a boss still pays its bounty.** Losing to a boss pays nothing.
- **Rerolling the boss is fine.** You always get the bounty of the boss you actually beat.

**Run Info has a Bounties tab** showing every bounty you've taken this run and how many times.

## Installation

1. Install [Steamodded](https://github.com/Steamodded/smods) 1.0.0~BETA-1620a or newer.
2. Download the latest release, unzip it, and put the folder in your `Mods` folder:

```
Mods/
  BossBounties/
    BossBounties.lua
    BossBounties.json
    assets/
      1x/bounties.png
      2x/bounties.png
```

### Config

- **Enable Boss Bounties** (on by default).
- **Test mode** (off by default). In a shop, Left Ctrl + G gives you the chosen boss's bounty, and Left Ctrl + H makes that boss the next Boss Blind. Pick the boss in the config screen.

## Compatibility

- **Don't run it alongside BossRewards.** Both open a pack at Cash Out. Boss Bounties writes a warning to the log if both are on.
- Choosing screens and highlighting a Joker need a mouse.

## Credits

- Idea from a comment by **@elizathegamer413**.
- Card text is rendered in **m6x11plus by Daniel Linssen** (managore.itch.io/m6x11). The font file is not included.
- The boss chips on each card are drawn from the game's own files while it runs. No game art is included in this mod.

## License

MIT
