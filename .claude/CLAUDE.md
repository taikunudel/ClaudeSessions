# ClaudeSessions App - Product Requirements Document

## Overview

ClaudeSessions is a native macOS (Swift/SwiftUI) app for browsing and reviewing Claude Code session transcripts. The app reads `.jsonl` session files from `~/.claude/projects/` and presents them in a three-panel layout: project sidebar, session list, and conversation detail.

**Source:** project root

---

## Style Change Policy
- **Every visual/style change must be recorded in this PRD** immediately after implementation
- If a new change conflicts with an existing PRD entry, flag the conflict to the user before updating
- The PRD is the single source of truth for how the app should look and behave

---

## Visual Design Requirements

### General Theme
- Clean, unified visual design across all three panels
- Light and dark mode support via custom `ClaudeThemePalette`
- Frosted glass / material effects on sidebar panel
- Consistent spacing, typography, and color usage throughout

### Toolbar Icons
- All toolbar icons use `theme.primaryText` by default (neutral/dark)
- Icons highlight to `theme.accent` color only on hover
- The trash/delete icon uses `theme.secondaryText` by default, NOT red — red only appears contextually
- Both sidebar and detail panel toolbars follow the same sizing and styling pattern

### Row Styles (Sidebar + Session List — must match)
- No persistent border on unselected rows (clean, borderless look)
- Subtle hover highlight (`panelHighlight.opacity(0.5)`) on mouse over
- Selected row has accent border (`opacity(0.55)`) and `panelHighlight.opacity(0.96)` fill
- Both panels use identical background, overlay, and hover logic

### Detail Panel Metadata
- Plain text, no card/box background — just the start date and a token usage line
- Start date in `theme.accent` (blue), token usage line in `secondaryText`
- Token usage shown as a single dot-separated line: `In · Out · Cache R · Cache W`

### Sidebar Scope Summary
- Plain text, no card/box background — just the path and total/visible count
- Uses `secondaryText` color, compact layout

### Section Labels
- "Index", "Summary", "Transcript" labels use consistent `12pt medium weight` + `secondaryText` color
- No monospaced font for section headers

### Panel Dividers
- Both panel dividers (sidebar↔session list and session list↔detail) use the same thin 1px line style
- No shadow on the sidebar panel — the divider line provides sufficient separation

---

## Window Chrome & Title Bar

### Traffic Lights (Close/Min/Max)
- Repositioned with custom `trafficLightLeadingInset` (18pt from left)
- Moved down by `trafficLightTopInset` (7pt) to vertically align with the sidebar toggle button

### Sidebar Toggle Button
- **Single button** positioned in the title bar, immediately to the right of the traffic light buttons
- Replaces the previous two duplicate toggles (one was in the sidebar toolbar, one in the session list header)
- Uses `sidebar.left` SF Symbol, 13pt semibold, `primaryText.opacity(0.7)`
- Reports its frame to `TitleBarDragView` for hit-test exclusion

### Double-Click to Zoom
- Double-clicking the title bar area maximizes the window to `screen.visibleFrame` (NOT macOS full-screen mode)
- Double-clicking again restores the previous window size
- Implemented via `TitleBarDragView` added to `themeFrame` (above SwiftUI views) with custom hit testing
- Hit test excludes traffic light buttons and the sidebar toggle button area

---

## Message & Conversation Display

### Message Merging
- All consecutive assistant messages (between user prompts) are merged into a single `Message` with combined content blocks
- This means each "assistant turn" is one bubble, regardless of how many API calls it took
- User messages (which contain only `tool_result` blocks) are dropped by the session parser since `tool_result` is not a recognized content block type

### Message Grouping
- Messages from the same role within a 10-minute window share a header (reduced from the original "same minute" grouping)

### No Message Collapse/Expand
- `isAutoCollapsible` always returns `false` — messages are never collapsed with the old expand/collapse mechanism
- The "Expand All" / "Collapse All" toolbar button has been removed

### Assistant Message Summarization (Apple Intelligence)
- Each merged assistant turn is summarized into **1-3 short sentences** using Apple Intelligence (`FoundationModels` / `SystemLanguageModel`)
- The summary is shown **collapsed by default** with a `>` chevron arrow (2-line limit) — clicking expands with animation
- When expanded, the `v` chevron + full summary text remains visible at the top (no line limit), with the full message content shown below
- Expand/collapse uses `easeInOut(duration: 0.25)` animation with opacity + slide transition on the content
- User messages are always shown in full (never summarized)
- **Caching:** Summaries are cached persistently to `~/Library/Caches/ClaudeSessions/message-summary-cache.json` using SHA256-based cache keys. On subsequent opens, cached summaries load instantly without re-generating.
- **Font:** Summary text uses monospaced font at `transcriptFontSize` (same as user prompt text)
- **Color:** Summary text uses `theme.primaryText.opacity(0.65)` (lighter than full black, matching user prompt text weight)
- **Prompt:** The AI is instructed to produce 1-3 short sentences, no preamble, no bullets, no markdown. Results are hard-capped at 300 characters / 3 sentences.

### Assistant Message Styling
- **No background color** on assistant messages (previously had warm/orange tint)
- **No left gutter line** on assistant messages (previously had warm-colored 2px line)
- User messages retain their blue accent background tint and left gutter line

### Tool Call Display
- Consecutive tool calls within a message are merged into a single collapsible group showing `> [wrench icon] N tool calls`
- Clicking the arrow expands to show individual tool call details
- Single tool calls show their summary text without the `N` count badge
- The `mergedToolSection` content group type handles messages with 2+ tool calls, collecting all tool uses across text-interleaved blocks

### Thinking Blocks
- Rendered as a compact `> THINKING` row with a chevron arrow toggle
- Uses `theme.secondaryText` color (NOT blue/accent — thinking is part of the agent's response)
- Collapsed by default; clicking expands to show the full thinking text
- Left border uses `secondaryText.opacity(0.2)` (very subtle)
- Implemented via a standalone `ThinkingBlockView` struct

---

## Navigation

### Floating Navigation Buttons
- Three buttons in a vertical pill at bottom-right of the detail panel:
  1. **Up chevron** — jump to previous user prompt
  2. **Down chevron** — jump to next user prompt
  3. **Arrow down to line** — jump to last user prompt (practical end of conversation)
- Buttons have a subtle card background with border
- Uses `ScrollViewReader` with `.id()` on each `MessageBubble` for programmatic scrolling
- Navigation state tracks `currentUserPromptNavIndex` which increments/decrements through the list of user prompt message IDs

---

## Technical Architecture

### Key Files
| File | Purpose |
|------|---------|
| `ClaudeSessionsApp.swift` | Window chrome, title bar drag view, traffic light positioning |
| `Views/ContentView.swift` | Three-panel layout, sidebar toggle, panel dividers |
| `Views/ProjectSidebar.swift` | Left panel with project folders, toolbar, scope summary |
| `Views/SessionListView.swift` | Middle panel with session rows, search, filters |
| `Views/ConversationView.swift` | Detail panel with transcript, navigation, summary generation |
| `Views/MessageBubble.swift` | Individual message rendering, tool calls, thinking blocks |
| `Views/ClaudeTheme.swift` | Color palette, panel surfaces, environment values |
| `Models/Message.swift` | Message data model, content blocks |
| `Models/Session.swift` | Session data model |
| `Services/SessionLoader.swift` | JSONL parsing, session loading |
| `Services/SessionAutoTitleGenerator.swift` | Apple Intelligence integration, summary caching |

### Apple Intelligence Integration
- Framework: `FoundationModels` (macOS 26.0+)
- Model: `SystemLanguageModel(useCase: .general)`
- Availability gated with `#if canImport(FoundationModels)` and `@available(macOS 26.0, *)`
- Used for: session titles, session summaries, tool call summaries, message summaries

### Caching
- Tool call summaries: `~/Library/Caches/ClaudeSessions/tool-run-summary-cache.json`
- Message summaries: `~/Library/Caches/ClaudeSessions/message-summary-cache.json`
- Both use NSCache (in-memory, 512 limit) + persistent JSON (4,000 entry limit with LRU eviction)
- Debounced async writes (1-second delay)

---

## Build & Deployment
- Xcode project at `/Users/theo/Projects/ClaudeSessions/ClaudeSessions.xcodeproj`
- Build: `xcodebuild -project ... -scheme ClaudeSessions -configuration Release build`
- Install: `rm -rf /Applications/ClaudeSessions.app && cp -R DerivedData/.../Release/ClaudeSessions.app /Applications/`
- **Important:** Must `rm -rf` the old app before copying — `cp -R` alone does NOT overwrite the locked binary
- **After each modification:** Always reinstall to `/Applications/` and reopen the app so changes can be verified
