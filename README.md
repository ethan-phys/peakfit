# PeakFit Studio

PeakFit Studio is a browser-based tool for fitting spectrum-line peak data.

## Run

The native macOS rebuild lives in `PeakFitSwift/`.

```bash
cd PeakFitSwift
./build_app.sh
open "dist/PeakFit Studio.app"
```

The build also creates `PeakFitSwift/dist/PeakFit Studio.dmg`, a drag-to-Applications
installer image for sharing with other Mac users. The app is ad-hoc signed and not
notarized, so first launch on another Mac may require Control-clicking the app and
choosing Open unless you sign/notarize it with an Apple Developer ID.

The previous browser-based implementation is backed up in `backup_web_app/`.

For the legacy web version, double-click `Open PeakFit.command`.

Open `index.html` directly in a browser, or serve the folder:

```bash
python3 -m http.server 5173
```

Then visit `http://127.0.0.1:5173/`.

## Features

- Paste or import one or more two-column spectrum datasets (`x`, intensity).
- Separate pasted datasets with blank lines or `# dataset name` headers.
- Import multiple `.csv`, `.txt`, or `.dat` files at once.
- Choose a fitting range.
- Automatically zoom the plot to the selected fitting range.
- Select Gaussian, Lorentzian, or pseudo-Voigt peak shapes.
- Use constant, linear, or no baseline.
- Fit 1-6 peaks across all loaded datasets in one run.
- Toggle group fit to optimize all loaded datasets together with shared peak centers.
- Seed center guesses from data.
- Fix peak centers while fitting width and amplitude.
- View measured data, full fitted curve, peak components, and residuals.
- Export JSON, `.csv`, or a standalone HTML report for all fitted datasets.
- Name single-dataset `.csv` exports as `fit_<rawdata-name>.csv`; multi-dataset `.csv` exports are packaged as separate files in `fit_reports.zip`.

## Report Contents

CSV exports keep the original and fitted data as the only data table. Dataset names, fitting model, fit statistics, and best-fit parameters are written above the table as `#` comment lines.
