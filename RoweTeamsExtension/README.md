# Rowe — Teams Deadlines (Chrome Extension)

Silently captures Microsoft Teams Assignments from `https://teams.cloud.microsoft/` (both via passive API response inspection and resilient DOM scraping across Forthcoming, Past due, and Completed tabs) and syncs them into Rowe as persistent daily-repeating tasks until their deadline date — automatically pinning in Teams purple when under 3 days remain.

## Load in Chrome (Developer Mode)
1. Open `chrome://extensions` in Chrome (or Arc / Brave / Edge).
2. Enable **Developer mode** (top-right toggle).
3. Click **Load unpacked** and select this folder: `RoweTeamsExtension`.
4. Click the extension icon in your toolbar and sign in with your Rowe account (default server `https://rowe.traverses.dpdns.org`) — or connect via a Rowe API Connection token.
5. Open `https://teams.cloud.microsoft/` → **Assignments**. Deadlines sync automatically in the background and appear live on macOS & iOS!
