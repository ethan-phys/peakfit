# PeakFit Studio

PeakFit Studio is a browser-based tool for fitting spectrum-line peak data.

## Run

Open `index.html` directly in a browser, or serve the folder:

```bash
python3 -m http.server 5173
```

Then visit `http://127.0.0.1:5173/`.

## Features

- Paste or import two-column spectrum data (`x`, intensity).
- Choose a fitting range.
- Select Gaussian, Lorentzian, or pseudo-Voigt peak shapes.
- Use constant, linear, or no baseline.
- Fit 1-6 peaks.
- Seed center guesses from data.
- Fix peak centers while fitting width and amplitude.
- View measured data, full fitted curve, peak components, and residuals.
- Export JSON, CSV fitted data, or a standalone HTML report.

## Report Contents

Exports include fit statistics, best-fit peak centers, widths, amplitudes, areas, fixed-center flags, and fitted data with residuals and component values.
