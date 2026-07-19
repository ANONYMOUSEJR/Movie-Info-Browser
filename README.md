# MovieInfoBrowser

MovieInfoBrowser is an interactive, colorized PowerShell console utility designed for cataloging, searching, and managing local movie directories. It integrates with The Movie Database (TMDB) API to fetch metadata, cache it locally, and provide a feature-rich terminal user interface.

## Features

- **Interactive Console UI**: A fully keyboard-driven menu system with dynamic paginated listings, page boundaries, and colorized directory path rendering. No-op commands (e.g. pressing `prev` on the first page) re-prompt instantly without redrawing the list.
- **TMDB API Integration**: Automatically queries TMDB for movie information, including titles, release years, runtimes, genres, ratings, and budgets.
- **Local JSON Caching**: Stores metadata locally to speed up cataloging and avoid redundant network requests.
- **Smart Disambiguation**: Interactive search resolution that prompts the user for matches on low-confidence folders, featuring an optional unattended auto-pick mode for batch imports.
- **Library Statistics**: Displays key metrics including average ratings, oldest and newest movies, total runtime breakdown, and a horizontal bar chart illustrating genre distribution.
- **Batch Exporting**: Generates detailed Markdown reports (`MovieInfoReport.md`) cataloging your entire library. Force-refetch mode always preserves watched/queued flags, and failed re-fetches keep the old cache entry.
- **Watch Queue & Watched List**: Dedicated full-screen views for both the watch queue (`Q`) and the watched list (`W`), with total runtimes, greyed-out `[MISSING]` entries for movies no longer on disk, and bulk management:
  - `#` — remove/unwatch individual movies (multi-number input: `1 3 5` or `1,3,5`)
  - `I` / `Invert` — keep only the selected numbers, remove everything else
  - `X` / `Clear` — wipe the entire list (confirmation required)
  - `C` — clear only missing movies (clears the flag only; cache entries and metadata are kept)
- **Portable List Export/Import**: Export your watched list, queue, or both to a timestamped portable JSON file (`MIB_Watched_2026-07-19_14-30-25.json`) and import it on any machine or after a cache reset. Importing works via the Settings menu or by **dragging & dropping the .json file onto the terminal window at almost any prompt**. Imports are additive (flags are only ever added, never removed), show a summary of the file's contents, let you print the contained lists (entries already in your library are greyed out), and create stub entries for movies not found locally — shown as `[MISSING]` until the folder exists again.
- **Direct Video Playback**: Triggers the system's default media player (such as VLC) directly from the movie detail screen to play the corresponding movie file.
- **Advanced Filters and Sorting**: Filter the directory list by watched status, cache status, top-level/nested folders, and specific genres. Sort by title, rating, release year, or runtime.
- **On-Demand Directory Rescanning**: Automatically rescans the filesystem when views are refreshed, keeping the UI in sync if files are added or deleted during execution.
- **Startup Integrity Warnings**: Missing queued and watched movies are flagged at startup, each with a prompt to clear their flags (cache entries are kept).

## Requirements

- **Operating System**: Windows 10/11 or Windows Server.
- **Shell**: PowerShell 5.1 or PowerShell Core 7+.
- **API Key**: A free API key from [The Movie Database](https://www.themoviedb.org/).

## Setup and Installation

1. Clone or download this repository to a local directory.
2. Paste your TMDB API key into the `$TmdbApiKey` variable near the top of `MovieInfoBrowser.ps1` (v3 API keys and v4 Read Access Tokens are both auto-detected).
3. Run the script from the directory containing your movie folders:
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File C:\path\to\MovieInfoBrowser.ps1
   ```

## Configuration

The script uses a configuration block at the beginning to handle directory parsing and concurrency. The default search ignores common extras folders (such as `Extras`, `Bonus`, `Behind the Scenes`, etc.) and handles files matching standard video extensions (`.mkv`, `.mp4`, `.avi`, etc.).

### Key Configuration Variables:
- `$ThreadCount`: Number of concurrent threads (RunspacePool) used for directory scanning. Set to `1` to run sequentially, which is recommended for single-core environments to avoid thread context-switching bottlenecks.
- `$PageSize`: Number of movies shown per page in the list view.
- `$RenderDelayMs`: Line-by-line render delay for the fade-in effect. Set to `0` to disable.
- `$BatchDelayMs`: Delay between TMDB requests during batch exports (rate limiting).
- `$VideoExtensions`: Array of video file extensions (e.g. `.mp4`, `.mkv`) used to identify valid movie folders.
- `$ExcludeFolders`: Array of folder names to exclude from directory scanning.

Local settings are preserved directly inside the `MovieInfoBrowser.ps1` script file when changed via the Settings menu. No configuration variables are stored in `MovieInfoCache.json`, keeping cache and settings distinct.

## Interface Guide

### Main Navigation
- **Numbers (1-N)**: Select a movie from the current view page to inspect its details.
- **N / P**: Go to Next or Previous page.
- **First / Last**: Jump directly to the start or end page of the library.
- **F / Filter**: Open the filter menu.
- **So / Sort**: Open the sorting menu.
- **R / Rand**: Launch the random movie picker.
- **Q / Queue**: Open the watch queue view (remove, invert, clear, clear-missing).
- **W / Watched**: Open the watched list view (unwatch, invert, clear, clear-missing).
- **St / Stats**: Access the Library Statistics Dashboard.
- **Se / Set**: Open the Cache and Settings menu.
  - **1**: Clear ALL cache — movies marked as watched or queued are **always kept**.
  - **2**: Clear cache for specific movies. Supports multi-number input (`1 3 5`) and inversion (`I 1 3 5` clears everything *except* 1, 3, and 5). This removes the entire cache entry, including flags.
  - **3**: Delete cache entries for missing movies — permanently removes the **entire** entry, including watched/queued flags. Use `C` in the Queue/Watched views instead if you only want to clear flags.
  - **6**: Change the list render delay (milliseconds). Default: `1` ms. Setting to `0` ms disables the line-by-line print delay.
  - **7**: Change the page size (number of movies shown per page). Default: `45`.
  - **8**: Change the TMDB API batch delay (milliseconds). Default: `250` ms.
  - **9**: Change the scanning thread count (concurrency). Default: `4`. Set to `1` on single-core systems.
  - **E**: Export watched/queued list to a portable `.json` file (choose watched only, queued only, or both; filename reflects the choice plus a date/time stamp).
  - **I**: Import a watched/queued list `.json` file — shows a rounded drag-and-drop box; paste a path, drag a file in, or press Enter to auto-detect the newest `MIB_*.json` in the script folder.
- **? / H**: Open the help manual.
- **0**: Clear current filters (if active) or return to the startup dashboard.

### Drag & Drop Import (works almost everywhere)
Dragging a `MIB_*.json` list export onto the terminal window while at the **startup dashboard, main movie list, watch queue, watched list, settings menu, or movie detail prompt** automatically opens the import screen for that file. Incompatible files show a clear error and return you to where you were.

### Import Screen
- Shows a summary: export date, type (watched/queued/both), movie counts, how many entries exist in your current library.
- **1 / 2 / 3**: Import watched flags, queued flags, or both.
- **4 / 5**: Print the watched or queued list contained in the file. Greyed-out entries already exist in your library (the flag is applied to their existing cache entry); `[NEW]` entries get a stub cache entry and appear as `[MISSING]` until the folder exists again.
- **0**: Go back without importing anything.

### Movie Details Screen
- **Re / Refresh**: Force update/overwrite the movie's TMDB metadata (watched/queued flags are preserved).
- **W / Watched**: Toggle the movie's watched status.
- **Q / Queue**: Toggle watch queue status.
- **S / Sim**: Display similar movies found on TMDB.
- **Ra / Rand**: Re-roll and select another random movie.
- **P / Play**: Run the target movie file in the system default media player.
- **0**: Go back to the movie list.

### Batch Operations
- **M**: Toggle multi-select mode. Mark individual movies and press `Go` to view or `E` to export the selection.
- **E**: Trigger batch export from the main list. When asked "Use cached data for already-fetched movies?", answering `n` force-refetches everything from TMDB — watched/queued flags are carried over onto the fresh data, and any movie that fails to re-fetch keeps its old cache entry.

## Troubleshooting

- **Encoding/Formatting Issues**: If the terminal is displaying garbled text instead of box borders, verify that the console has UTF-8 encoding enabled:
  ```powershell
  [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
  ```
  The script file itself must remain saved with a UTF-8 BOM to parse correctly in Windows PowerShell 5.1 environments.
- **Garbled input after a drag & drop**: Some terminals paste dropped paths with surrounding quotes or a leading `&` — the script strips these automatically.
- **Missing API Key**: The script validates `$TmdbApiKey` at startup and prints setup instructions if it is missing or left as the placeholder.

## License

This project is licensed under the [MIT LICENSE](LICENSE).
