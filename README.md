# MovieInfoBrowser

MovieInfoBrowser is an interactive, colorized PowerShell console utility designed for cataloging, searching, and managing local movie directories. It integrates with The Movie Database (TMDB) API to fetch metadata, cache it locally, and provide a feature-rich terminal user interface.

## What's New in v1.2

- **Multi-search support**: search now queries TMDB Movies, TV Shows, Miniseries, and Documentaries (`search/multi`), expanding search coverage across all media types
- **Interactive `[Re]fresh` & Re-match**: pressing `Re` on a movie details screen or re-matching via Settings always opens the match resolution picker, providing direct access to **Manual Search (`M`)**
- **Similar-movie lookup**: interactive, browsable TMDB suggestion list — results are never written to your local cache
- **Post-play action menu**: mark watched, toggle queue, play another file, or find similar movies right after your player exits
- **Poster viewer**: open the TMDB poster in a desktop window from any detail screen
- **Batch export polish**: Escape cancels mid-batch, elapsed time + per-movie average on completion, 25 ms default API delay
- **UX polish**: red `[Uncached]` indicator, cyan bracket highlighting, empty-filter auto-clear, greyed-out unavailable options, 0-to-cancel on invert prompts

## Features

- **Interactive Console UI**: A fully keyboard-driven menu system with dynamic paginated listings, page boundaries, and colorized directory path rendering. No-op commands (e.g. pressing `prev` on the first page) re-prompt instantly without redrawing the list. Uncached entries carry a red `[Uncached]` tag; active key letters are highlighted in cyan.
- **TMDB API Integration**: Automatically queries TMDB for movie information, including titles, release years, runtimes, genres, ratings, and budgets.
- **Local JSON Caching**: Stores metadata locally to speed up cataloging and avoid redundant network requests.
- **Similar Movie Discovery**: Press `S` on any detail view to pull TMDB's similar-movie suggestions into an interactive pick-list. Open a suggestion's full details, jump back to the list, and pick another — suggestion results are fetched live and never written to your cache.
- **Poster Viewer**: Press `Po` on a detail view to open the movie's poster (w780) in a resizable desktop window.
- **Smart Disambiguation**: Interactive search resolution that prompts the user for matches on low-confidence folders, featuring an optional unattended auto-pick mode for batch imports. If the auto-matches aren't right, press `M` for **Manual Search** to type any title and search TMDB directly (each result shows title, release date, and a short synopsis; more than 10 results page with a `Show more` option; only a bare `0` in the search box goes back, so titles starting with `0` like `007` still search).
- **Library Statistics**: Displays key metrics including average ratings, oldest and newest movies, total runtime breakdown, and a horizontal bar chart illustrating genre distribution. When every movie in the library is already cached, the export option is greyed out and blocked with an explanatory message.
- **Batch Exporting**: Generates detailed Markdown reports (`MovieInfoReport.md`) cataloging your entire library. Force-refetch mode always preserves watched/queued flags, and failed re-fetches keep the old cache entry. Press **Escape** at any point to cancel a running batch cleanly; completed exports report total elapsed time and a per-movie average.
- **Watch Queue & Watched List**: Dedicated full-screen views for both the watch queue (`Q`) and the watched list (`W`), with total runtimes, greyed-out `[MISSING]` entries for movies no longer on disk, and bulk management:
  - `#` — remove/unwatch individual movies (multi-number input: `1 3 5` or `1,3,5`)
  - `I` / `Invert` ("Inv. Removal") — keep only the selected numbers, remove everything else
  - `X` / `Clear` — wipe the entire list (confirmation required)
  - `C` — clear only missing movies (clears the flag only; cache entries and metadata are kept)
  - `0` — cancel out of any of these prompts without making changes
- **Portable List Export/Import**: Export your watched list, queue, or both to a timestamped portable JSON file (`MIB_Watched_2026-07-19_14-30-25.json`) and import it on any machine or after a cache reset. Importing works via the Settings menu or by **dragging & dropping the .json file onto the terminal window at almost any prompt** (the queue and watched menus print a hint so the shortcut is discoverable). Imports are additive (flags are only ever added, never removed), show a summary of the file's contents, let you print the contained lists (entries already in your library are greyed out), offer **library-only import** modes that skip missing movies instead of creating stubs, and create stub entries for movies not found locally in full-import mode — shown as `[MISSING]` until the folder exists again.
- **Direct Video Playback**: Triggers the system's default media player (such as VLC) directly from the movie detail screen. When the player exits, a **post-play menu** lets you mark the movie watched, toggle its queue flag, play another file, or look up similar movies — without returning to the list first.
- **Advanced Filters and Sorting**: Filter the directory list by watched status, cache status, top-level/nested folders, and specific genres. Sort by title, rating, release year, or runtime. If your filters leave an empty list, they are automatically cleared with a one-time notice so you never land on a dead screen.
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
- `$BatchDelayMs`: Delay between TMDB requests during batch exports (rate limiting). Default: `25` ms.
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
  - **4 / E**: Export watched/queued list to a portable `.json` file (choose watched only, queued only, or both; filename reflects the choice plus a date/time stamp).
  - **5**: View the cached movies list.
  - **6**: Re-match a cached movie to a different TMDB result.
  - **7**: Change the list render delay (milliseconds). Default: `1` ms. Setting to `0` ms disables the line-by-line print delay.
  - **8**: Change the page size (number of movies shown per page). Default: `45`.
  - **9**: Change the TMDB API batch delay (milliseconds). Default: `25` ms.
  - **10**: Change the scanning thread count (concurrency). Default: `4`. Set to `1` on single-core systems.
  - **I**: Import a watched/queued list `.json` file — shows a rounded drag-and-drop box; paste a path, drag a file in, or press Enter to auto-detect the newest `MIB_*.json` in the script folder.
- **? / H**: Open the help manual.
- **0**: Clear current filters (if active) or return to the startup dashboard.

### Drag & Drop Import (works almost everywhere)
Dragging a `MIB_*.json` list export onto the terminal window while at the **startup dashboard, main movie list, watch queue, watched list, settings menu, or movie detail prompt** automatically opens the import screen for that file. Incompatible files show a clear error and return you to where you were.

### Import Screen
- Shows a summary: export date, type (watched/queued/both), movie counts, and how many entries exist in your current library vs. not found locally.
- **1 / 2 / 3**: Full import — apply watched flags, queued flags, or both. Movies not found locally get a stub cache entry and appear as `[MISSING]` until the folder exists again.
- **4 / 5**: Print the watched or queued list contained in the file. Greyed-out entries already exist in your library (the flag is applied to their existing cache entry); `[NEW]` entries would get stubs.
- **6 / 7 / 8**: Library-only import — apply watched flags, queued flags, or both, but only to movies present in your local folders. Missing movies are skipped entirely (no stubs created).
- **0**: Go back without importing anything.

All imports are additive: they only ever add flags, never remove them.

### Movie Details Screen
- **Re / Refresh**: Force update/overwrite the movie's TMDB metadata (watched/queued flags are preserved) — opens the match resolution picker so you can confirm the current match, pick another result, or press `M` for **Manual Search**.
- **W / Watched**: Toggle the movie's watched status.
- **Q / Queue**: Toggle watch queue status.
- **S / Sim**: Fetch similar movies from TMDB into an interactive pick-list — open a suggestion's details, then return to the list to pick another. Suggestions are never written to cache.
- **Po / Poster**: Open the movie's poster in a desktop window.
- **Ra / Rand**: Re-roll and select another random movie.
- **P / Play**: Run the target movie file in the system default media player. After the player exits, a post-play menu offers: mark watched, toggle queue, play another file, or find similar movies.
- **0**: Go back to the movie list.

### Batch Operations
- **M**: Toggle multi-select mode. Mark individual movies (supports ranges: `2-8`, or mixed like `1,3-5,9`; selections are always displayed and processed in ascending order) and press `Go` to view or `E` to export the selection. Use `Q` to toggle the watch queue or `W` to toggle watched status for all selected movies at once (true toggle - already-flagged movies are unflagged; you stay in multi-select mode with your selection kept).
- **E** (`[E]xport Info`): Trigger batch export from the main list. When asked "Use cached data for already-fetched movies?", answering `n` force-refetches everything from TMDB (empty or invalid input re-prompts with a hint; `0` cancels) — watched/queued flags are carried over onto the fresh data, and any movie that fails to re-fetch keeps its old cache entry. Press **Escape** at any point during the batch to cancel cleanly; finished exports report total elapsed time and a per-movie average.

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
