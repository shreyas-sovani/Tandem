# Tandem UI makeover

Software · fintech testnet bridge for developers and testers. Primary action: Bridge tUSDC.

Taste Skill deal: collage, cool-grey-cobalt, Manrope and JetBrains Mono, sharp surfaces, pill actions, ring mark, card-style navigation, spaced rhythm and a dark footer. Cobalt identifies actions on the cool grey workspace. The app’s live controls occupy the collage window, with room to operate them at every width. The route diagram is the supporting visual. Use the dealt liquid-type moment on a display heading and a restrained sky ground around the bridge window. [Taste Skill 2.5.1](https://github.com/leonxlnx/taste-skill/tree/f6b76575f949707b4e3c37cd86cb44b0b98643e8)

## Pages and copy

| Route | First screen | Supporting content |
| --- | --- | --- |
| Bridge | “Bridge test tUSDC” and the actual transfer form. “Move tUSDC between Base Sepolia and Unichain Sepolia. A Reactive contract on Lasna settles the transfer.” Show route, amount, recipient, quote and the primary action. | Group deadline and fee controls under transfer settings. Keep wallet and faucet setup close by, followed by the transfer timeline when a sample runs. |
| Pool | “Testnet liquidity” with side-by-side chain balances and a clear sample-state label. | Group pool totals, fee curve and deposit controls by purpose. Preserve the chart’s table and explain unavailable data beside the relevant action or value. |
| Proof | “Transfer proof” with source, hub and destination in sequence. | Show published results if the existing view provides them. Otherwise retain an explicit empty state and describe the explorer links a result would contain. |

Use the names of chains, assets and actions the user sees on screen. Keep mock state, wallet status, transaction restrictions and failure messages next to the controls they affect. Keep the app navigation compact and move RPC inspection and mock fault controls into an accessible disclosure.

The transfer window stays fully accessible as settings, quotes and errors expand. Mock controls and the footer use their content height. Label mock amounts wherever they could be mistaken for live balances or measurements. The mock bridge uses fixture status without contacting testnet RPCs. The RPC error preview still exercises the blocked state.

## Implementation and verification

1. Establish shared typography, colors, spacing, focus, motion and action styles. Bring in only the Taste Skill assets used by the views.
2. Delegate the shell, Bridge and onboarding, and Pool and Proof as separate changes. Preserve the Next.js routes, wallet integration, fixtures, form gating, and existing contract and SDK behavior.
3. Integrate at 1440, 1024, 768, 390 and 320 px. Check keyboard navigation, responsive overflow, reduced motion, and mock connection, quote, pause and RPC error states. Run the Taste Skill gate, TypeScript checks, frontend build, frontend model checks and HTTP smoke checks.
