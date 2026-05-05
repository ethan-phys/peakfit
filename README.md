# PeakFit Studio

PeakFit Studio is a browser-based tool for fitting spectrum-line peak data.

## Run

Open `index.html` directly in a browser, or serve the folder:

```bash
python3 -m http.server 5173
```

Then visit `http://127.0.0.1:5173/`.

## Features

- Paste or import one or more two-column spectrum datasets (`x`, intensity).
- Separate pasted datasets with blank lines or `# dataset name` headers.
- Import multiple `.csv`, `.scv`, `.txt`, or `.dat` files at once.
- Choose a fitting range.
- Automatically zoom the plot to the selected fitting range.
- Select Gaussian, Lorentzian, or pseudo-Voigt peak shapes.
- Use constant, linear, or no baseline.
- Fit 1-6 peaks across all loaded datasets in one run.
- Seed center guesses from data.
- Fix peak centers while fitting width and amplitude.
- View measured data, full fitted curve, peak components, and residuals.
- Export JSON, `.scv`, or a standalone HTML report for all fitted datasets.
- Name single-dataset `.scv` exports as `fit_<rawdata-name>.scv`; multi-dataset `.scv` exports are packaged as separate files in `fit_reports.zip`.

## Report Contents

Exports include each dataset name, fitting model, fit statistics, best-fit peak centers, widths, amplitudes, areas, fractional areas, fixed-center flags, and fitted data with residuals and component values.
