"use strict";

const state = {
  datasets: [],
  activeDatasetIndex: 0,
  data: [],
  fit: null,
  activeTab: "summary",
};

const MAX_PEAK_COUNT = 12;

const els = {
  dataInput: document.getElementById("dataInput"),
  datasetSelect: document.getElementById("datasetSelect"),
  fileInput: document.getElementById("fileInput"),
  importBtn: document.getElementById("importBtn"),
  exampleBtn: document.getElementById("exampleBtn"),
  fitBtn: document.getElementById("fitBtn"),
  exportBtn: document.getElementById("exportBtn"),
  rangeMin: document.getElementById("rangeMin"),
  rangeMax: document.getElementById("rangeMax"),
  useFullRangeBtn: document.getElementById("useFullRangeBtn"),
  modelType: document.getElementById("modelType"),
  baselineType: document.getElementById("baselineType"),
  groupFit: document.getElementById("groupFit"),
  peakCount: document.getElementById("peakCount"),
  peakConstraints: document.getElementById("peakConstraints"),
  seedPeaksBtn: document.getElementById("seedPeaksBtn"),
  spectrumCanvas: document.getElementById("spectrumCanvas"),
  residualCanvas: document.getElementById("residualCanvas"),
  statusText: document.getElementById("statusText"),
  statsList: document.getElementById("statsList"),
  peaksTable: document.getElementById("peaksTable"),
  reportContent: document.getElementById("reportContent"),
  tabs: document.querySelectorAll(".tab"),
  downloadJsonBtn: document.getElementById("downloadJsonBtn"),
  downloadCsvBtn: document.getElementById("downloadCsvBtn"),
  downloadHtmlBtn: document.getElementById("downloadHtmlBtn"),
};

function generateExampleData() {
  const sampleA = generateExampleDataset({ label: "Sample A", xShift: 0, scale: 1, baselineOffset: 0 });
  const sampleB = generateExampleDataset({ label: "Sample B", xShift: 1.4, scale: 0.82, baselineOffset: 7 });
  return [sampleA, sampleB].join("\n\n");
}

function generateExampleDataset({ label, xShift, scale, baselineOffset }) {
  const rows = [`# ${label}`];
  for (let i = 0; i <= 360; i += 1) {
    const x = 20 + (i / 360) * 80;
    const baseline = 18 + baselineOffset + 0.08 * (x - 60);
    const y =
      baseline +
      145 * scale * gaussian(x, 48.2 + xShift, 2.6) +
      88 * scale * gaussian(x, 62.7 + xShift * 0.6, 4.1) +
      44 * scale * lorentzian(x, 78.5 - xShift * 0.4, 2.2) +
      3.5 * Math.sin(x * 0.9) +
      2.2 * Math.sin(x * 2.7);
    rows.push(`${format(x, 5)}, ${format(y, 5)}`);
  }
  return rows.join("\n");
}

function gaussian(x, center, width) {
  const sigma = Math.max(width, 1e-9);
  const z = (x - center) / sigma;
  return Math.exp(-0.5 * z * z);
}

function lorentzian(x, center, width) {
  const gamma = Math.max(width, 1e-9);
  const z = (x - center) / gamma;
  return 1 / (1 + z * z);
}

function peakValue(x, peak, modelType) {
  if (modelType === "lorentzian") return peak.amplitude * lorentzian(x, peak.center, peak.width);
  if (modelType === "pseudoVoigt") {
    return peak.amplitude * (0.5 * gaussian(x, peak.center, peak.width) + 0.5 * lorentzian(x, peak.center, peak.width));
  }
  return peak.amplitude * gaussian(x, peak.center, peak.width);
}

function parseData(text) {
  const rows = [];
  text
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter(Boolean)
    .forEach((line) => {
      const cleaned = line.replace(/,/g, " ");
      const parts = cleaned.split(/\s+/).map(Number).filter(Number.isFinite);
      if (parts.length >= 2) rows.push({ x: parts[0], y: parts[1] });
    });
  rows.sort((a, b) => a.x - b.x);
  return rows;
}

function parseDatasets(text) {
  const datasets = [];
  let currentName = "";
  let currentLines = [];

  const flush = () => {
    const data = parseData(currentLines.join("\n"));
    if (data.length) {
      datasets.push({
        name: currentName || `Dataset ${datasets.length + 1}`,
        data,
        fit: null,
      });
    }
    currentName = "";
    currentLines = [];
  };

  text.split(/\r?\n/).forEach((line) => {
    const trimmed = line.trim();
    if (!trimmed) {
      flush();
      return;
    }
    if (trimmed.startsWith("#")) {
      flush();
      currentName = trimmed.replace(/^#+\s*/, "") || `Dataset ${datasets.length + 1}`;
      return;
    }
    currentLines.push(line);
  });
  flush();
  return datasets;
}

function activeDataset() {
  return state.datasets[state.activeDatasetIndex] || { name: "Dataset 1", data: [], fit: null };
}

function syncActiveDataset() {
  const dataset = activeDataset();
  state.data = dataset.data;
  state.fit = dataset.fit;
}

function clearFits() {
  state.datasets.forEach((dataset) => {
    dataset.fit = null;
  });
  state.fit = null;
}

function renderDatasetSelect() {
  els.datasetSelect.innerHTML = "";
  state.datasets.forEach((dataset, index) => {
    const option = document.createElement("option");
    option.value = String(index);
    option.textContent = `${dataset.name} (${dataset.data.length} pts${dataset.fit ? ", fitted" : ""})`;
    els.datasetSelect.appendChild(option);
  });
  els.datasetSelect.disabled = state.datasets.length <= 1;
  els.datasetSelect.value = String(state.activeDatasetIndex);
}

function dataBounds(data) {
  if (!data.length) return null;
  return { min: data[0].x, max: data[data.length - 1].x };
}

function nearlyEqual(a, b) {
  return Math.abs(a - b) <= Math.max(1, Math.abs(a), Math.abs(b)) * 1e-9;
}

function syncDataFromInput({ resetRange = false } = {}) {
  const previousBounds = dataBounds(state.data);
  const previousName = activeDataset().name;
  const previousByName = new Map(state.datasets.map((dataset) => [dataset.name, dataset]));
  const previousMin = Number(els.rangeMin.value);
  const previousMax = Number(els.rangeMax.value);
  const nextDatasets = parseDatasets(els.dataInput.value);
  nextDatasets.forEach((dataset) => {
    dataset.fit = previousByName.get(dataset.name)?.fit || null;
  });
  state.datasets = nextDatasets;
  const sameDatasetIndex = nextDatasets.findIndex((dataset) => dataset.name === previousName);
  state.activeDatasetIndex = sameDatasetIndex >= 0 ? sameDatasetIndex : clamp(state.activeDatasetIndex, 0, Math.max(nextDatasets.length - 1, 0));
  syncActiveDataset();
  renderDatasetSelect();
  const nextBounds = dataBounds(state.data);
  if (!nextBounds) {
    if (resetRange) {
      els.rangeMin.value = "";
      els.rangeMax.value = "";
    }
    return;
  }

  const hasRange = Number.isFinite(previousMin) && Number.isFinite(previousMax) && previousMin < previousMax;
  const wasFullRange =
    previousBounds && hasRange && nearlyEqual(previousMin, previousBounds.min) && nearlyEqual(previousMax, previousBounds.max);
  const rangeMissesData = hasRange && (previousMax < nextBounds.min || previousMin > nextBounds.max);
  const shouldResetRange = resetRange === true || !hasRange || (resetRange === "auto" && (wasFullRange || rangeMissesData));

  if (shouldResetRange) {
    els.rangeMin.value = format(nextBounds.min, 6);
    els.rangeMax.value = format(nextBounds.max, 6);
  }
}

function getFitRangeData() {
  syncDataFromInput();
  return getDatasetFitRangeData(activeDataset());
}

function getDatasetFitRangeData(dataset) {
  const min = Number(els.rangeMin.value);
  const max = Number(els.rangeMax.value);
  if (!Number.isFinite(min) || !Number.isFinite(max) || min >= max) {
    throw new Error("Choose a valid fit range.");
  }
  const selected = dataset.data.filter((p) => p.x >= min && p.x <= max);
  if (selected.length < 8) throw new Error(`${dataset.name} needs at least 8 points in the fit range.`);
  return selected;
}

function buildConstraintRows() {
  const count = clamp(Math.round(Number(els.peakCount.value) || 1), 1, MAX_PEAK_COUNT);
  els.peakCount.value = String(count);
  const seeds = estimateInitialPeaks(getSelectedOrAllData(), count);
  const existing = readConstraints();
  els.peakConstraints.innerHTML = "";
  for (let i = 0; i < count; i += 1) {
    const saved = existing[i] || {};
    const center = Number.isFinite(saved.center) ? saved.center : seeds[i]?.center;
    const fixed = Boolean(saved.fixed);
    const row = document.createElement("div");
    row.className = "constraint-row";
    row.innerHTML = `
      <div class="peak-index">P${i + 1}</div>
      <label>Center guess<input type="number" step="any" class="center-input" value="${format(center || 0, 6)}"></label>
      <label class="check-label"><input type="checkbox" class="fixed-input" ${fixed ? "checked" : ""}> Fixed</label>
    `;
    els.peakConstraints.appendChild(row);
  }
}

function readConstraints() {
  return [...els.peakConstraints.querySelectorAll(".constraint-row")].map((row) => ({
    center: Number(row.querySelector(".center-input").value),
    fixed: row.querySelector(".fixed-input").checked,
  }));
}

function getSelectedOrAllData() {
  syncDataFromInput();
  const min = Number(els.rangeMin.value);
  const max = Number(els.rangeMax.value);
  if (Number.isFinite(min) && Number.isFinite(max) && min < max) {
    const selected = state.data.filter((p) => p.x >= min && p.x <= max);
    if (selected.length) return selected;
  }
  return state.data;
}

function estimateInitialPeaks(data, count) {
  if (!data.length) return [];
  const yMin = Math.min(...data.map((p) => p.y));
  const yMax = Math.max(...data.map((p) => p.y));
  const span = data[data.length - 1].x - data[0].x || 1;
  const candidates = [];
  for (let i = 1; i < data.length - 1; i += 1) {
    if (data[i].y >= data[i - 1].y && data[i].y >= data[i + 1].y) candidates.push(data[i]);
  }
  candidates.sort((a, b) => b.y - a.y);
  const minGap = span / (count * 3 + 1);
  const peaks = [];
  for (const candidate of candidates) {
    if (peaks.every((p) => Math.abs(p.center - candidate.x) > minGap)) {
      peaks.push({
        center: candidate.x,
        amplitude: Math.max(candidate.y - yMin, (yMax - yMin) / 4),
        width: span / (count * 8 + 4),
      });
    }
    if (peaks.length === count) break;
  }
  while (peaks.length < count) {
    const fraction = (peaks.length + 1) / (count + 1);
    peaks.push({
      center: data[0].x + span * fraction,
      amplitude: Math.max((yMax - yMin) / 2, 1),
      width: span / (count * 8 + 4),
    });
  }
  peaks.sort((a, b) => a.center - b.center);
  return peaks;
}

function initialFitModel(data) {
  const count = clamp(Math.round(Number(els.peakCount.value) || 1), 1, MAX_PEAK_COUNT);
  const constraints = readConstraints();
  const seeds = estimateInitialPeaks(data, count);
  const xSpan = data[data.length - 1].x - data[0].x || 1;
  const yValues = data.map((p) => p.y);
  const yMin = Math.min(...yValues);
  const yMax = Math.max(...yValues);
  return {
    modelType: els.modelType.value,
    baselineType: els.baselineType.value,
    peaks: seeds.map((seed, i) => ({
      amplitude: Math.max(seed.amplitude, 1e-6),
      center: Number.isFinite(constraints[i]?.center) ? constraints[i].center : seed.center,
      width: Math.max(seed.width, xSpan / 200, 1e-6),
      fixedCenter: Boolean(constraints[i]?.fixed),
    })),
    baseline: {
      c0: els.baselineType.value === "none" ? 0 : yMin,
      c1: els.baselineType.value === "linear" ? (yValues[yValues.length - 1] - yValues[0]) / xSpan : 0,
      x0: data[0].x,
    },
    yMin,
    yMax,
    xSpan,
  };
}

function modelY(x, model) {
  let y = 0;
  if (model.baselineType === "constant") y += model.baseline.c0;
  if (model.baselineType === "linear") y += model.baseline.c0 + model.baseline.c1 * (x - model.baseline.x0);
  for (const peak of model.peaks) y += peakValue(x, peak, model.modelType);
  return y;
}

function componentY(x, peak, model) {
  return peakValue(x, peak, model.modelType);
}

function flattenModel(model) {
  const vector = [];
  const meta = [];
  if (model.baselineType !== "none") {
    vector.push(model.baseline.c0);
    meta.push({ type: "baseline", key: "c0" });
  }
  if (model.baselineType === "linear") {
    vector.push(model.baseline.c1);
    meta.push({ type: "baseline", key: "c1" });
  }
  model.peaks.forEach((peak, index) => {
    vector.push(peak.amplitude);
    meta.push({ type: "peak", index, key: "amplitude" });
    if (!peak.fixedCenter) {
      vector.push(peak.center);
      meta.push({ type: "peak", index, key: "center" });
    }
    vector.push(peak.width);
    meta.push({ type: "peak", index, key: "width" });
  });
  return { vector, meta };
}

function applyVector(model, vector, meta) {
  const next = {
    ...model,
    baseline: { ...model.baseline },
    peaks: model.peaks.map((peak) => ({ ...peak })),
  };
  meta.forEach((item, i) => {
    const value = vector[i];
    if (item.type === "baseline") {
      next.baseline[item.key] = value;
      return;
    }
    if (item.key === "amplitude") next.peaks[item.index].amplitude = Math.max(value, 0);
    if (item.key === "center") next.peaks[item.index].center = value;
    if (item.key === "width") next.peaks[item.index].width = Math.max(value, next.xSpan / 10000, 1e-9);
  });
  next.peaks.sort((a, b) => a.center - b.center);
  return next;
}

function sse(data, model) {
  let sum = 0;
  for (const point of data) {
    const r = point.y - modelY(point.x, model);
    sum += r * r;
  }
  return sum;
}

function scoreVector(data, initial, vector, meta) {
  return sse(data, applyVector(initial, vector, meta));
}

function fitModel(data) {
  const initial = initialFitModel(data);
  const { vector, meta } = flattenModel(initial);
  let current = vector.slice();
  let currentModel = applyVector(initial, current, meta);
  let best = sse(data, currentModel);
  let steps = meta.map((item) => {
    if (item.key === "center") return initial.xSpan / 18;
    if (item.key === "width") return initial.xSpan / 20;
    if (item.key === "c1") return Math.max((initial.yMax - initial.yMin) / initial.xSpan / 3, 0.01);
    return Math.max((initial.yMax - initial.yMin) / 3, 1);
  });

  for (let iter = 0; iter < 180; iter += 1) {
    let improved = false;
    for (let i = 0; i < current.length; i += 1) {
      const original = current[i];
      let localBestValue = current[i];
      let localBestScore = best;
      current[i] = original + steps[i];
      let score = scoreVector(data, initial, current, meta);
      if (score < localBestScore) {
        localBestScore = score;
        localBestValue = current[i];
      }
      current[i] = original - steps[i];
      score = scoreVector(data, initial, current, meta);
      if (score < localBestScore) {
        localBestScore = score;
        localBestValue = current[i];
      }
      current[i] = original;
      if (localBestScore < best) {
        current[i] = localBestValue;
        best = localBestScore;
        improved = true;
      }
    }
    if (!improved) {
      let maxStep = 0;
      for (let i = 0; i < steps.length; i += 1) {
        steps[i] *= 0.62;
        maxStep = Math.max(maxStep, Math.abs(steps[i]));
      }
      if (maxStep < 1e-8) break;
    }
  }

  currentModel = applyVector(initial, current, meta);
  return buildFitResult(data, currentModel);
}

function groupScoreVector(fitInputs, initialModels, vector, meta) {
  return groupSse(fitInputs, applyGroupVector(initialModels, vector, meta));
}

function fitGroupModels(fitInputs) {
  const initialModels = fitInputs.map(({ data }) => initialFitModel(data));
  const sharedCenters = initialModels[0].peaks.map((peak) => peak.center);
  initialModels.forEach((model) => {
    model.peaks.forEach((peak, peakIndex) => {
      peak.center = sharedCenters[peakIndex];
      peak.groupSharedCenter = true;
    });
    model.groupFit = true;
  });

  const { vector, meta } = flattenGroupModels(initialModels);
  let current = vector.slice();
  let currentModels = applyGroupVector(initialModels, current, meta);
  let best = groupSse(fitInputs, currentModels);
  let steps = meta.map((item) => groupStep(item, initialModels));

  for (let iter = 0; iter < 180; iter += 1) {
    let improved = false;
    for (let i = 0; i < current.length; i += 1) {
      const original = current[i];
      let localBestValue = current[i];
      let localBestScore = best;
      current[i] = original + steps[i];
      let score = groupScoreVector(fitInputs, initialModels, current, meta);
      if (score < localBestScore) {
        localBestScore = score;
        localBestValue = current[i];
      }
      current[i] = original - steps[i];
      score = groupScoreVector(fitInputs, initialModels, current, meta);
      if (score < localBestScore) {
        localBestScore = score;
        localBestValue = current[i];
      }
      current[i] = original;
      if (localBestScore < best) {
        current[i] = localBestValue;
        best = localBestScore;
        improved = true;
      }
    }
    if (!improved) {
      let maxStep = 0;
      for (let i = 0; i < steps.length; i += 1) {
        steps[i] *= 0.62;
        maxStep = Math.max(maxStep, Math.abs(steps[i]));
      }
      if (maxStep < 1e-8) break;
    }
  }

  currentModels = applyGroupVector(initialModels, current, meta);
  return fitInputs.map(({ data }, index) => {
    const result = buildFitResult(data, currentModels[index]);
    result.groupFit = {
      enabled: true,
      datasetCount: fitInputs.length,
      sharedCenters: currentModels[index].peaks.map((peak) => peak.center),
      totalSse: best,
    };
    return result;
  });
}

function buildFitResult(data, model) {
  const fitted = data.map((p) => {
    const yFit = modelY(p.x, model);
    return {
      x: p.x,
      y: p.y,
      yFit,
      residual: p.y - yFit,
      components: model.peaks.map((peak) => componentY(p.x, peak, model)),
    };
  });
  const residuals = fitted.map((p) => p.residual);
  const yMean = mean(data.map((p) => p.y));
  const ssRes = residuals.reduce((sum, r) => sum + r * r, 0);
  const ssTot = data.reduce((sum, p) => sum + Math.pow(p.y - yMean, 2), 0);
  const paramCount = flattenModel(model).vector.length;
  const dof = Math.max(data.length - paramCount, 1);
  const rmse = Math.sqrt(ssRes / data.length);
  const reducedChi2 = ssRes / dof;
  const r2 = ssTot > 0 ? 1 - ssRes / ssTot : 1;
  const maxAbsResidual = Math.max(...residuals.map(Math.abs));
  return {
    model,
    fitted,
    stats: {
      points: data.length,
      parameters: paramCount,
      dof,
      sse: ssRes,
      rmse,
      reducedChi2,
      r2,
      maxAbsResidual,
    },
    range: {
      min: data[0].x,
      max: data[data.length - 1].x,
    },
  };
}

function flattenGroupModels(models) {
  const vector = [];
  const meta = [];
  const reference = models[0];
  reference.peaks.forEach((peak, peakIndex) => {
    if (!peak.fixedCenter) {
      vector.push(peak.center);
      meta.push({ type: "sharedCenter", peakIndex, key: "center", xSpan: reference.xSpan });
    }
  });

  models.forEach((model, modelIndex) => {
    if (model.baselineType !== "none") {
      vector.push(model.baseline.c0);
      meta.push({ type: "baseline", modelIndex, key: "c0" });
    }
    if (model.baselineType === "linear") {
      vector.push(model.baseline.c1);
      meta.push({ type: "baseline", modelIndex, key: "c1" });
    }
    model.peaks.forEach((peak, peakIndex) => {
      vector.push(peak.amplitude);
      meta.push({ type: "peak", modelIndex, peakIndex, key: "amplitude" });
      vector.push(peak.width);
      meta.push({ type: "peak", modelIndex, peakIndex, key: "width" });
    });
  });
  return { vector, meta };
}

function applyGroupVector(initialModels, vector, meta) {
  const nextModels = initialModels.map((model) => ({
    ...model,
    baseline: { ...model.baseline },
    peaks: model.peaks.map((peak) => ({ ...peak })),
  }));
  const sharedCenters = nextModels[0].peaks.map((peak) => peak.center);
  meta.forEach((item, i) => {
    const value = vector[i];
    if (item.type === "sharedCenter") {
      sharedCenters[item.peakIndex] = value;
      return;
    }
    const model = nextModels[item.modelIndex];
    if (item.type === "baseline") {
      model.baseline[item.key] = value;
      return;
    }
    const peak = model.peaks[item.peakIndex];
    if (item.key === "amplitude") peak.amplitude = Math.max(value, 0);
    if (item.key === "width") peak.width = Math.max(value, model.xSpan / 10000, 1e-9);
  });

  nextModels.forEach((model) => {
    model.peaks.forEach((peak, peakIndex) => {
      peak.center = sharedCenters[peakIndex];
      peak.groupSharedCenter = true;
    });
    model.groupFit = true;
  });
  return nextModels;
}

function groupSse(fitInputs, models) {
  return fitInputs.reduce((sum, input, index) => sum + sse(input.data, models[index]), 0);
}

function groupStep(item, models) {
  const model = models[item.modelIndex ?? 0];
  if (item.type === "sharedCenter") return item.xSpan / 18;
  if (item.key === "width") return model.xSpan / 20;
  if (item.key === "c1") return Math.max((model.yMax - model.yMin) / model.xSpan / 3, 0.01);
  return Math.max((model.yMax - model.yMin) / 3, 1);
}

function drawAll() {
  drawSpectrum();
  drawResiduals();
  renderResults();
}

function drawSpectrum() {
  const canvas = els.spectrumCanvas;
  const ctx = canvas.getContext("2d");
  const data = state.data;
  clearCanvas(ctx, canvas);
  if (!data.length) {
    drawEmpty(ctx, canvas, "Paste or import spectrum data to begin");
    return;
  }
  const fit = state.fit;
  const plotWindow = spectrumPlotWindow(data);
  const yValues = plotWindow.data.map((p) => p.y);
  if (fit) fit.fitted.forEach((p) => yValues.push(p.yFit, ...p.components));
  const bounds = padBounds(plotWindow.xMin, plotWindow.xMax, Math.min(...yValues), Math.max(...yValues));
  const plot = makePlot(canvas, bounds);
  drawGrid(ctx, plot, bounds);
  drawRange(ctx, plot, bounds);
  drawPolyline(ctx, plot, plotWindow.data, "#26343b", 1.35, (p) => p.y);
  if (fit) {
    const colors = ["#d8911d", "#c64b48", "#7c67c7", "#277a50", "#a16c42", "#5e7d8b"];
    fit.model.peaks.forEach((_, index) => {
      drawPolyline(ctx, plot, fit.fitted, colors[index % colors.length], 1.05, (p) => baselineAt(p.x, fit.model) + p.components[index]);
    });
    drawPolyline(ctx, plot, fit.fitted, "rgba(17, 138, 138, 0.62)", 2.4, (p) => p.yFit);
  }
  drawAxesLabels(ctx, plot, "x", "intensity");
}

function spectrumPlotWindow(data) {
  const min = Number(els.rangeMin.value);
  const max = Number(els.rangeMax.value);
  if (Number.isFinite(min) && Number.isFinite(max) && min < max) {
    const rangedData = data.filter((p) => p.x >= min && p.x <= max);
    if (rangedData.length >= 2) {
      return { data: rangedData, xMin: min, xMax: max };
    }
  }
  return { data, xMin: data[0].x, xMax: data[data.length - 1].x };
}

function drawResiduals() {
  const canvas = els.residualCanvas;
  const ctx = canvas.getContext("2d");
  clearCanvas(ctx, canvas);
  if (!state.fit) {
    drawEmpty(ctx, canvas, "Residuals appear after fitting");
    return;
  }
  const values = state.fit.fitted.map((p) => p.residual);
  const maxAbs = Math.max(...values.map(Math.abs), 1);
  const bounds = {
    xMin: state.fit.range.min,
    xMax: state.fit.range.max,
    yMin: -maxAbs * 1.2,
    yMax: maxAbs * 1.2,
  };
  const plot = makePlot(canvas, bounds, { top: 14, right: 18, bottom: 28, left: 52 });
  drawGrid(ctx, plot, bounds);
  drawZero(ctx, plot, bounds);
  drawPolyline(ctx, plot, state.fit.fitted, "#c64b48", 1.25, (p) => p.residual);
  drawAxesLabels(ctx, plot, "x", "residual");
}

function clearCanvas(ctx, canvas) {
  const ratio = window.devicePixelRatio || 1;
  const rect = canvas.getBoundingClientRect();
  canvas.width = Math.max(Math.floor(rect.width * ratio), 1);
  canvas.height = Math.max(Math.floor(rect.height * ratio), 1);
  ctx.setTransform(ratio, 0, 0, ratio, 0, 0);
  ctx.clearRect(0, 0, rect.width, rect.height);
}

function makePlot(canvas, bounds, margin = { top: 20, right: 20, bottom: 38, left: 56 }) {
  const rect = canvas.getBoundingClientRect();
  const width = rect.width;
  const height = rect.height;
  return {
    left: margin.left,
    top: margin.top,
    right: width - margin.right,
    bottom: height - margin.bottom,
    width: width - margin.left - margin.right,
    height: height - margin.top - margin.bottom,
    x: (value) => margin.left + ((value - bounds.xMin) / (bounds.xMax - bounds.xMin || 1)) * (width - margin.left - margin.right),
    y: (value) => height - margin.bottom - ((value - bounds.yMin) / (bounds.yMax - bounds.yMin || 1)) * (height - margin.top - margin.bottom),
  };
}

function drawGrid(ctx, plot, bounds) {
  ctx.save();
  ctx.strokeStyle = "#e7ecef";
  ctx.lineWidth = 1;
  ctx.fillStyle = "#6f7e86";
  ctx.font = "11px Inter, system-ui, sans-serif";
  for (let i = 0; i <= 5; i += 1) {
    const xVal = bounds.xMin + ((bounds.xMax - bounds.xMin) * i) / 5;
    const x = plot.x(xVal);
    ctx.beginPath();
    ctx.moveTo(x, plot.top);
    ctx.lineTo(x, plot.bottom);
    ctx.stroke();
    ctx.fillText(format(xVal, 3), x - 14, plot.bottom + 18);
  }
  for (let i = 0; i <= 4; i += 1) {
    const yVal = bounds.yMin + ((bounds.yMax - bounds.yMin) * i) / 4;
    const y = plot.y(yVal);
    ctx.beginPath();
    ctx.moveTo(plot.left, y);
    ctx.lineTo(plot.right, y);
    ctx.stroke();
    ctx.fillText(format(yVal, 3), 8, y + 4);
  }
  ctx.strokeStyle = "#b9c5ca";
  ctx.strokeRect(plot.left, plot.top, plot.width, plot.height);
  ctx.restore();
}

function drawRange(ctx, plot, bounds) {
  const min = Number(els.rangeMin.value);
  const max = Number(els.rangeMax.value);
  if (!Number.isFinite(min) || !Number.isFinite(max)) return;
  ctx.save();
  ctx.fillStyle = "rgba(17, 138, 138, 0.10)";
  const x0 = clamp(plot.x(Math.max(min, bounds.xMin)), plot.left, plot.right);
  const x1 = clamp(plot.x(Math.min(max, bounds.xMax)), plot.left, plot.right);
  ctx.fillRect(x0, plot.top, Math.max(x1 - x0, 0), plot.height);
  ctx.restore();
}

function drawPolyline(ctx, plot, rows, color, width, yAccessor) {
  if (rows.length < 2) return;
  ctx.save();
  ctx.strokeStyle = color;
  ctx.lineWidth = width;
  ctx.beginPath();
  rows.forEach((point, index) => {
    const x = plot.x(point.x);
    const y = plot.y(yAccessor(point));
    if (index === 0) ctx.moveTo(x, y);
    else ctx.lineTo(x, y);
  });
  ctx.stroke();
  ctx.restore();
}

function drawZero(ctx, plot, bounds) {
  ctx.save();
  ctx.strokeStyle = "#8c9aa1";
  ctx.setLineDash([4, 4]);
  ctx.beginPath();
  ctx.moveTo(plot.left, plot.y(0));
  ctx.lineTo(plot.right, plot.y(0));
  ctx.stroke();
  ctx.restore();
}

function drawAxesLabels(ctx, plot, xLabel, yLabel) {
  ctx.save();
  ctx.fillStyle = "#53626a";
  ctx.font = "12px Inter, system-ui, sans-serif";
  ctx.fillText(xLabel, plot.right - 10, plot.bottom + 32);
  ctx.translate(16, plot.top + 58);
  ctx.rotate(-Math.PI / 2);
  ctx.fillText(yLabel, 0, 0);
  ctx.restore();
}

function drawEmpty(ctx, canvas, label) {
  const rect = canvas.getBoundingClientRect();
  ctx.save();
  ctx.fillStyle = "#6b7981";
  ctx.font = "14px Inter, system-ui, sans-serif";
  ctx.textAlign = "center";
  ctx.fillText(label, rect.width / 2, rect.height / 2);
  ctx.restore();
}

function baselineAt(x, model) {
  if (model.baselineType === "constant") return model.baseline.c0;
  if (model.baselineType === "linear") return model.baseline.c0 + model.baseline.c1 * (x - model.baseline.x0);
  return 0;
}

function renderResults() {
  const dataset = activeDataset();
  if (!state.fit) {
    els.statsList.innerHTML = `<dt>Status</dt><dd>Not fitted</dd>`;
    els.peaksTable.innerHTML = `<tr><td colspan="6">No fit yet</td></tr>`;
    renderReport();
    return;
  }
  const stats = state.fit.stats;
  els.statsList.innerHTML = `
    <dt>Dataset</dt><dd>${escapeHtml(dataset.name)}</dd>
    <dt>Loaded datasets</dt><dd>${state.datasets.length}</dd>
    <dt>Group fit</dt><dd>${state.fit.model.groupFit ? "Enabled" : "Off"}</dd>
    <dt>Points</dt><dd>${stats.points}</dd>
    <dt>Parameters</dt><dd>${stats.parameters}</dd>
    <dt>Degrees of freedom</dt><dd>${stats.dof}</dd>
    <dt>R²</dt><dd>${format(stats.r2, 6)}</dd>
    <dt>RMSE</dt><dd>${format(stats.rmse, 6)}</dd>
    <dt>Reduced χ²</dt><dd>${format(stats.reducedChi2, 6)}</dd>
    <dt>Max |residual|</dt><dd>${format(stats.maxAbsResidual, 6)}</dd>
  `;
  els.peaksTable.innerHTML = state.fit.model.peaks
    .map((peak, index) => {
      const area = peakArea(peak, state.fit.model.modelType);
      const fractionalArea = peakFractionalArea(peak, state.fit);
      return `
        <tr>
          <td>P${index + 1}${peak.fixedCenter ? '<span class="fixed-badge">fixed</span>' : ""}</td>
          <td>${format(peak.center, 4)}</td>
          <td>${format(peak.width, 4)}</td>
          <td>${format(peak.amplitude, 4)}</td>
          <td>${format(area, 4)}</td>
          <td>${format(fractionalArea, 6)}</td>
        </tr>
      `;
    })
    .join("");
  renderReport();
}

function peakArea(peak, modelType) {
  if (modelType === "lorentzian") return Math.PI * peak.amplitude * peak.width;
  if (modelType === "pseudoVoigt") {
    return 0.5 * peak.amplitude * peak.width * Math.sqrt(2 * Math.PI) + 0.5 * Math.PI * peak.amplitude * peak.width;
  }
  return peak.amplitude * peak.width * Math.sqrt(2 * Math.PI);
}

function totalPeakArea(fit) {
  return fit.model.peaks.reduce((sum, peak) => sum + peakArea(peak, fit.model.modelType), 0);
}

function peakFractionalArea(peak, fit) {
  const totalArea = totalPeakArea(fit);
  if (!Number.isFinite(totalArea) || Math.abs(totalArea) < 1e-12) return 0;
  return peakArea(peak, fit.model.modelType) / totalArea;
}

function renderReport() {
  const dataset = activeDataset();
  if (!state.fit) {
    els.reportContent.innerHTML = "Fit results and fitted data will appear here.";
    return;
  }
  if (state.activeTab === "summary") {
    const s = state.fit.stats;
    els.reportContent.innerHTML = `
      <strong>Dataset:</strong> ${escapeHtml(dataset.name)} (${state.datasets.filter((item) => item.fit).length} of ${state.datasets.length} fitted)<br>
      <strong>Model:</strong> ${labelFor(els.modelType.value)} with ${state.fit.model.peaks.length} peak(s), ${labelFor(els.baselineType.value)} baseline${state.fit.model.groupFit ? ", group fit" : ""}<br>
      <strong>Equation:</strong> ${escapeHtml(modelFormula(state.fit.model))}<br>
      <strong>Range:</strong> ${format(state.fit.range.min, 6)} to ${format(state.fit.range.max, 6)}<br>
      <strong>Fit statistics:</strong> R² ${format(s.r2, 6)}, RMSE ${format(s.rmse, 6)}, reduced χ² ${format(s.reducedChi2, 6)}, SSE ${format(s.sse, 6)}<br>
      <strong>Report contents:</strong> statistics, best-fit peak values, and fitted x/y data with residuals and components.
    `;
    return;
  }
  if (state.activeTab === "params") {
    els.reportContent.innerHTML = `<pre>${parameterText(state.fit)}</pre>`;
    return;
  }
  els.reportContent.innerHTML = `<pre>${fittedCsv(state.fit).split("\n").slice(0, 30).join("\n")}\n...</pre>`;
}

function parameterText(fit) {
  const lines = ["parameter,value"];
  bestFitParameters(fit).forEach((param) => {
    lines.push([param.name, format(param.value, 10)].join(","));
  });
  lines.push("");
  lines.push("peak,center,width,amplitude,area,fractional_area,fixed_center");
  fit.model.peaks.forEach((peak, i) => {
    lines.push(
      [
        `P${i + 1}`,
        format(peak.center, 8),
        format(peak.width, 8),
        format(peak.amplitude, 8),
        format(peakArea(peak, fit.model.modelType), 8),
        format(peakFractionalArea(peak, fit), 10),
        peak.fixedCenter ? "true" : "false",
      ].join(","),
    );
  });
  return lines.join("\n");
}

function modelFormula(model) {
  const baseline =
    model.baselineType === "none" ? "0" : model.baselineType === "constant" ? "c0" : "c0 + c1 * (x - x0)";
  const shape =
    model.modelType === "lorentzian"
      ? "A_i / (1 + ((x - center_i) / width_i)^2)"
      : model.modelType === "pseudoVoigt"
        ? "A_i * (0.5 * exp(-0.5 * ((x - center_i) / width_i)^2) + 0.5 / (1 + ((x - center_i) / width_i)^2))"
        : "A_i * exp(-0.5 * ((x - center_i) / width_i)^2)";
  return `y(x) = ${baseline} + sum_i(${shape})`;
}

function bestFitParameters(fit) {
  const params = [];
  if (fit.model.baselineType !== "none") {
    params.push({ name: "baseline.c0", value: fit.model.baseline.c0 });
  }
  if (fit.model.baselineType === "linear") {
    params.push({ name: "baseline.c1", value: fit.model.baseline.c1 });
    params.push({ name: "baseline.x0", value: fit.model.baseline.x0 });
  }
  fit.model.peaks.forEach((peak, index) => {
    const prefix = `P${index + 1}`;
    params.push({ name: `${prefix}.center`, value: peak.center });
    params.push({ name: `${prefix}.width`, value: peak.width });
    params.push({ name: `${prefix}.amplitude`, value: peak.amplitude });
    params.push({ name: `${prefix}.area`, value: peakArea(peak, fit.model.modelType) });
    params.push({ name: `${prefix}.fractional_area`, value: peakFractionalArea(peak, fit) });
  });
  return params;
}

function fittedCsv(fit) {
  const headers = ["x", "y_observed", "y_fit", "residual"];
  fit.model.peaks.forEach((_, i) => headers.push(`component_P${i + 1}`));
  const lines = [csvRow(headers)];
  fit.fitted.forEach((row) => {
    lines.push(
      csvRow([
        format(row.x, 10),
        format(row.y, 10),
        format(row.yFit, 10),
        format(row.residual, 10),
        ...row.components.map((value) => format(value, 10)),
      ]),
    );
  });
  return lines.join("\n");
}

function reportCsv(fit, datasetName = activeDataset().name) {
  const rows = [
    csvComment(`dataset: ${datasetName}`),
    csvComment(`fitting_model.peak_shape: ${fit.model.modelType}`),
    csvComment(`fitting_model.baseline: ${fit.model.baselineType}`),
    csvComment(`fitting_model.group_fit: ${fit.model.groupFit ? "true" : "false"}`),
    csvComment(`fitting_model.formula: ${modelFormula(fit.model)}`),
    csvComment(`fitting_model.range_min: ${format(fit.range.min, 10)}`),
    csvComment(`fitting_model.range_max: ${format(fit.range.max, 10)}`),
    csvComment("statistics"),
  ];

  Object.entries(fit.stats).forEach(([key, value]) => {
    rows.push(csvComment(`${key}: ${format(value, 10)}`));
  });

  rows.push(csvComment("best_fit_parameters"));
  bestFitParameters(fit).forEach((param) => {
    rows.push(csvComment(`${param.name}: ${format(param.value, 10)}`));
  });

  rows.push(csvComment("best_fit_peaks"));
  rows.push(csvComment("peak,center,width,amplitude,area,fractional_area,fixed_center"));
  fit.model.peaks.forEach((peak, index) => {
    rows.push(
      csvComment([
        `P${index + 1}`,
        format(peak.center, 10),
        format(peak.width, 10),
        format(peak.amplitude, 10),
        format(peakArea(peak, fit.model.modelType), 10),
        format(peakFractionalArea(peak, fit), 10),
        peak.fixedCenter ? "true" : "false",
      ].join(",")),
    );
  });

  rows.push("", fittedCsv(fit));
  return rows.join("\n");
}

function reportAllCsv() {
  return requireFits()
    .map((dataset) => reportCsv(dataset.fit, dataset.name))
    .join("\n\n");
}

function reportFiles() {
  const usedNames = new Set();
  return requireFits().map((dataset, index) => ({
    name: reportFileName(dataset.name, index, usedNames),
    content: reportCsv(dataset.fit, dataset.name),
  }));
}

function reportFileName(datasetName, index, usedNames) {
  const withoutExtension = String(datasetName || `dataset_${index + 1}`).replace(/\.[^.]+$/, "");
  const base = withoutExtension
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "_")
    .replace(/^_+|_+$/g, "") || `dataset_${index + 1}`;
  let candidate = `fit_${base}.csv`;
  let suffix = 2;
  while (usedNames.has(candidate)) {
    candidate = `fit_${base}_${suffix}.csv`;
    suffix += 1;
  }
  usedNames.add(candidate);
  return candidate;
}

function csvRow(values) {
  return values.map(csvCell).join(",");
}

function csvCell(value) {
  const text = String(value ?? "");
  if (/[",\n\r]/.test(text)) return `"${text.replace(/"/g, '""')}"`;
  return text;
}

function csvComment(value) {
  return `# ${String(value).replace(/\r?\n/g, " ")}`;
}

function requireFit() {
  if (!state.fit) throw new Error("Run a fit before exporting.");
  return state.fit;
}

function requireFits() {
  const fitted = state.datasets.filter((dataset) => dataset.fit);
  if (!fitted.length) throw new Error("Run a fit before exporting.");
  return fitted;
}

function exportPayload(fit = requireFit(), datasetName = activeDataset().name) {
  return {
    dataset: datasetName,
    model: {
      shape: fit.model.modelType,
      baseline: fit.model.baselineType,
      groupFit: Boolean(fit.model.groupFit),
      formula: modelFormula(fit.model),
      range: fit.range,
      baselineParameters: {
        c0: fit.model.baseline.c0,
        c1: fit.model.baseline.c1,
        x0: fit.model.baseline.x0,
      },
    },
    statistics: fit.stats,
    bestFitParameters: bestFitParameters(fit),
    peaks: fit.model.peaks.map((peak, index) => ({
      id: `P${index + 1}`,
      center: peak.center,
      width: peak.width,
      amplitude: peak.amplitude,
      area: peakArea(peak, fit.model.modelType),
      fractionalArea: peakFractionalArea(peak, fit),
      fixedCenter: peak.fixedCenter,
    })),
    fittedData: fit.fitted,
  };
}

function exportAllPayload() {
  return {
    createdAt: new Date().toISOString(),
    datasetCount: requireFits().length,
    datasets: requireFits().map((dataset) => exportPayload(dataset.fit, dataset.name)),
  };
}

function htmlReport(fit, datasetName = activeDataset().name) {
  const payload = exportPayload(fit, datasetName);
  const parameterRows = payload.bestFitParameters
    .map((param) => `<tr><td>${escapeHtml(param.name)}</td><td>${format(param.value, 10)}</td></tr>`)
    .join("");
  const peakRows = payload.peaks
    .map(
      (peak) =>
        `<tr><td>${peak.id}</td><td>${format(peak.center, 8)}</td><td>${format(peak.width, 8)}</td><td>${format(peak.amplitude, 8)}</td><td>${format(peak.area, 8)}</td><td>${format(peak.fractionalArea, 10)}</td><td>${peak.fixedCenter}</td></tr>`,
    )
    .join("");
  return `<!doctype html>
<html><head><meta charset="utf-8"><title>PeakFit Report</title>
<style>body{font-family:Arial,sans-serif;margin:32px;color:#1e2a31}table{border-collapse:collapse;width:100%;margin:16px 0}td,th{border:1px solid #ccd6da;padding:7px;text-align:right}td:first-child,th:first-child{text-align:left}code{background:#eef3f4;padding:2px 5px}</style></head>
<body>
<h1>PeakFit Report</h1>
<p><strong>Dataset:</strong> ${escapeHtml(payload.dataset)}</p>
<h2>Fitting Model</h2>
<p><strong>Peak shape:</strong> ${payload.model.shape}, <strong>Baseline:</strong> ${payload.model.baseline}, <strong>Group fit:</strong> ${payload.model.groupFit}, <strong>Range:</strong> ${format(fit.range.min, 8)} to ${format(fit.range.max, 8)}</p>
<p><strong>Equation:</strong> <code>${escapeHtml(payload.model.formula)}</code></p>
<h2>Statistics</h2>
<p>Points: ${payload.statistics.points}, Parameters: ${payload.statistics.parameters}, DOF: ${payload.statistics.dof}, R²: ${format(payload.statistics.r2, 8)}, RMSE: ${format(payload.statistics.rmse, 8)}, Reduced χ²: ${format(payload.statistics.reducedChi2, 8)}, SSE: ${format(payload.statistics.sse, 8)}</p>
<h2>Best-Fit Parameters</h2>
<table><thead><tr><th>Parameter</th><th>Value</th></tr></thead><tbody>${parameterRows}</tbody></table>
<h2>Best-Fit Peaks</h2>
<table><thead><tr><th>Peak</th><th>Center</th><th>Width</th><th>Amplitude</th><th>Area</th><th>Fractional Area</th><th>Fixed Center</th></tr></thead><tbody>${peakRows}</tbody></table>
<h2>Fitted Data</h2>
<p>The full fitted data is included in JSON and CSV exports. First rows:</p>
<pre>${escapeHtml(fittedCsv(fit).split("\n").slice(0, 20).join("\n"))}</pre>
</body></html>`;
}

function htmlAllReport() {
  const createdAt = new Date().toISOString();
  const reports = requireFits()
    .map((dataset) => htmlReport(dataset.fit, dataset.name).replace(/^<!doctype html>[\s\S]*?<body>|<\/body><\/html>$/g, ""))
    .join("<hr>");
  return `<!doctype html>
<html><head><meta charset="utf-8"><title>PeakFit Report</title>
<style>body{font-family:Arial,sans-serif;margin:32px;color:#1e2a31}table{border-collapse:collapse;width:100%;margin:16px 0}td,th{border:1px solid #ccd6da;padding:7px;text-align:right}td:first-child,th:first-child{text-align:left}code{background:#eef3f4;padding:2px 5px}hr{border:0;border-top:2px solid #ccd6da;margin:28px 0}</style></head>
<body>
<h1>PeakFit Multi-Dataset Report</h1>
<p><strong>Created:</strong> ${createdAt}</p>
${reports}
</body></html>`;
}

function download(filename, content, type) {
  downloadBlob(filename, new Blob([content], { type }));
}

function downloadBlob(filename, blob) {
  const url = URL.createObjectURL(blob);
  const link = document.createElement("a");
  link.href = url;
  link.download = filename;
  link.click();
  URL.revokeObjectURL(url);
}

function zipBlob(files) {
  const encoder = new TextEncoder();
  const now = new Date();
  const { dosTime, dosDate } = zipDateParts(now);
  const localParts = [];
  const centralParts = [];
  let offset = 0;

  files.forEach((file) => {
    const nameBytes = encoder.encode(file.name);
    const dataBytes = encoder.encode(file.content);
    const crc = crc32(dataBytes);
    const localHeader = binaryHeader([
      [4, 0x04034b50],
      [2, 20],
      [2, 0x0800],
      [2, 0],
      [2, dosTime],
      [2, dosDate],
      [4, crc],
      [4, dataBytes.length],
      [4, dataBytes.length],
      [2, nameBytes.length],
      [2, 0],
    ]);
    localParts.push(localHeader, nameBytes, dataBytes);

    const centralHeader = binaryHeader([
      [4, 0x02014b50],
      [2, 20],
      [2, 20],
      [2, 0x0800],
      [2, 0],
      [2, dosTime],
      [2, dosDate],
      [4, crc],
      [4, dataBytes.length],
      [4, dataBytes.length],
      [2, nameBytes.length],
      [2, 0],
      [2, 0],
      [2, 0],
      [2, 0],
      [4, 0],
      [4, offset],
    ]);
    centralParts.push(centralHeader, nameBytes);
    offset += localHeader.length + nameBytes.length + dataBytes.length;
  });

  const centralSize = centralParts.reduce((sum, part) => sum + part.length, 0);
  const endHeader = binaryHeader([
    [4, 0x06054b50],
    [2, 0],
    [2, 0],
    [2, files.length],
    [2, files.length],
    [4, centralSize],
    [4, offset],
    [2, 0],
  ]);
  return new Blob([...localParts, ...centralParts, endHeader], { type: "application/zip" });
}

function binaryHeader(fields) {
  const size = fields.reduce((sum, [bytes]) => sum + bytes, 0);
  const buffer = new ArrayBuffer(size);
  const view = new DataView(buffer);
  let offset = 0;
  fields.forEach(([bytes, value]) => {
    if (bytes === 2) view.setUint16(offset, value, true);
    if (bytes === 4) view.setUint32(offset, value >>> 0, true);
    offset += bytes;
  });
  return new Uint8Array(buffer);
}

function zipDateParts(date) {
  const year = Math.max(date.getFullYear(), 1980);
  return {
    dosTime: (date.getHours() << 11) | (date.getMinutes() << 5) | Math.floor(date.getSeconds() / 2),
    dosDate: ((year - 1980) << 9) | ((date.getMonth() + 1) << 5) | date.getDate(),
  };
}

const crcTable = Array.from({ length: 256 }, (_, index) => {
  let value = index;
  for (let i = 0; i < 8; i += 1) {
    value = value & 1 ? 0xedb88320 ^ (value >>> 1) : value >>> 1;
  }
  return value >>> 0;
});

function crc32(bytes) {
  let crc = 0xffffffff;
  bytes.forEach((byte) => {
    crc = crcTable[(crc ^ byte) & 0xff] ^ (crc >>> 8);
  });
  return (crc ^ 0xffffffff) >>> 0;
}

function downloadScvReports() {
  const files = reportFiles();
  if (files.length === 1) {
    download(files[0].name, files[0].content, "text/csv");
    return;
  }
  downloadBlob("fit_reports.zip", zipBlob(files));
}

function handleFit() {
  try {
    syncDataFromInput();
    if (!state.datasets.length) throw new Error("Load at least one dataset before fitting.");
    const fitInputs = state.datasets.map((dataset) => ({ dataset, data: getDatasetFitRangeData(dataset) }));
    const groupFit = els.groupFit.checked && fitInputs.length > 1;
    els.statusText.textContent = `${groupFit ? "Group fitting" : "Fitting"} ${fitInputs.length} dataset${fitInputs.length === 1 ? "" : "s"}...`;
    window.setTimeout(() => {
      try {
        if (groupFit) {
          const fits = fitGroupModels(fitInputs);
          fitInputs.forEach(({ dataset }, index) => {
            dataset.fit = fits[index];
          });
        } else {
          fitInputs.forEach(({ dataset, data }) => {
            dataset.fit = fitModel(data);
          });
        }
        syncActiveDataset();
        renderDatasetSelect();
        els.statusText.textContent = `${groupFit ? "Group fit" : "Fit"} complete: ${fitInputs.length} dataset${fitInputs.length === 1 ? "" : "s"}. Active R² ${format(state.fit.stats.r2, 5)}.`;
        drawAll();
      } catch (error) {
        els.statusText.textContent = error.message;
      }
    }, 20);
  } catch (error) {
    els.statusText.textContent = error.message;
    drawAll();
  }
}

function useFullRange() {
  syncDataFromInput();
  if (!state.data.length) return;
  els.rangeMin.value = format(state.data[0].x, 6);
  els.rangeMax.value = format(state.data[state.data.length - 1].x, 6);
  clearFits();
  buildConstraintRows();
  drawAll();
}

function loadExample() {
  els.dataInput.value = generateExampleData();
  clearFits();
  els.rangeMin.value = "";
  els.rangeMax.value = "";
  useFullRange();
  els.peakCount.value = "3";
  buildConstraintRows();
  drawAll();
  els.statusText.textContent = "Two example datasets loaded. Adjust the model or fit all datasets.";
}

function labelFor(value) {
  return value
    .replace(/([A-Z])/g, " $1")
    .replace(/^./, (c) => c.toUpperCase());
}

function format(value, digits = 4) {
  if (!Number.isFinite(value)) return "";
  if (Math.abs(value) >= 10000 || (Math.abs(value) > 0 && Math.abs(value) < 0.001)) return value.toExponential(Math.min(digits, 6));
  return Number(value.toFixed(digits)).toString();
}

function mean(values) {
  return values.reduce((sum, value) => sum + value, 0) / values.length;
}

function clamp(value, min, max) {
  return Math.min(Math.max(value, min), max);
}

function padBounds(xMin, xMax, yMin, yMax) {
  const yPad = (yMax - yMin || 1) * 0.08;
  return { xMin, xMax, yMin: yMin - yPad, yMax: yMax + yPad };
}

function escapeHtml(value) {
  return value.replace(/[&<>"']/g, (char) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#039;" })[char]);
}

els.exampleBtn.addEventListener("click", loadExample);
els.importBtn.addEventListener("click", () => els.fileInput.click());
els.fitBtn.addEventListener("click", handleFit);
els.exportBtn.addEventListener("click", () => els.downloadHtmlBtn.click());
els.useFullRangeBtn.addEventListener("click", useFullRange);
els.peakCount.addEventListener("change", buildConstraintRows);
els.seedPeaksBtn.addEventListener("click", buildConstraintRows);
els.datasetSelect.addEventListener("change", () => {
  state.activeDatasetIndex = Number(els.datasetSelect.value) || 0;
  syncActiveDataset();
  buildConstraintRows();
  drawAll();
});
els.dataInput.addEventListener("input", () => {
  syncDataFromInput({ resetRange: "auto" });
  clearFits();
  buildConstraintRows();
  drawAll();
});
els.rangeMin.addEventListener("change", () => {
  clearFits();
  buildConstraintRows();
  drawAll();
});
els.rangeMax.addEventListener("change", () => {
  clearFits();
  buildConstraintRows();
  drawAll();
});
els.modelType.addEventListener("change", () => {
  clearFits();
  drawAll();
});
els.baselineType.addEventListener("change", () => {
  clearFits();
  drawAll();
});
els.groupFit.addEventListener("change", () => {
  clearFits();
  drawAll();
});
els.fileInput.addEventListener("change", async (event) => {
  const files = [...event.target.files];
  if (!files.length) return;
  const blocks = await Promise.all(
    files.map(async (file) => `# ${file.name}\n${await file.text()}`),
  );
  els.dataInput.value = blocks.join("\n\n");
  clearFits();
  els.rangeMin.value = "";
  els.rangeMax.value = "";
  useFullRange();
  buildConstraintRows();
  els.statusText.textContent = `${files.length} file${files.length === 1 ? "" : "s"} imported.`;
});
els.tabs.forEach((tab) => {
  tab.addEventListener("click", () => {
    els.tabs.forEach((item) => item.classList.remove("active"));
    tab.classList.add("active");
    state.activeTab = tab.dataset.tab;
    renderReport();
  });
});
els.downloadJsonBtn.addEventListener("click", () => {
  try {
    download("peakfit-report.json", JSON.stringify(exportAllPayload(), null, 2), "application/json");
  } catch (error) {
    els.statusText.textContent = error.message;
  }
});
els.downloadCsvBtn.addEventListener("click", () => {
  try {
    downloadScvReports();
  } catch (error) {
    els.statusText.textContent = error.message;
  }
});
els.downloadHtmlBtn.addEventListener("click", () => {
  try {
    download("peakfit-report.html", htmlAllReport(), "text/html");
  } catch (error) {
    els.statusText.textContent = error.message;
  }
});
window.addEventListener("resize", drawAll);

loadExample();
