// In-process content moderation (merged from the former ../moderation-service Python app).
// Same two open-source models, same labels/thresholds, run on CPU via Transformers.js
// (ONNX Runtime) instead of PyTorch — no external API, no per-request cost, no GPU use:
//   1. CLIP (Xenova/clip-vit-base-patch32) zero-shot image classification — one pass answers
//      both "is this a craft/art object" and "is it explicit/violent".
//   2. Detoxify "original" (Xenova/toxic-bert = unitary/toxic-bert) for prompt text —
//      independent sigmoid score per category, flagged at DETOXIFY_THRESHOLD.
// Models download once to Transformers.js's cache on first start, then load from disk.
const DETOXIFY_THRESHOLD = Number(process.env.DETOXIFY_THRESHOLD) || 0.5

const CRAFT_ART_LABEL =
  'a professional photo of a handmade craft or art object, such as pottery, ceramics, ' +
  'a woven textile, woodwork, bamboo craft, metalwork, or a sculpture'
const REJECT_LABELS = [
  'a photo of a person',
  'sexually explicit or nude content',
  'violent or graphic content',
  'a random photo unrelated to crafts or art',
]
const ALL_LABELS = [CRAFT_ART_LABEL, ...REJECT_LABELS]

let clip = null
let toxic = null
let RawImage = null
let loading = null

// Loads both models once. Called at startup; checks await it, so a request arriving while
// models are still loading waits instead of failing.
function loadModels() {
  if (!loading) {
    loading = (async () => {
      const tf = await import('@huggingface/transformers')
      RawImage = tf.RawImage
      console.log('[moderation] loading CLIP (Xenova/clip-vit-base-patch32)...')
      clip = await tf.pipeline('zero-shot-image-classification', 'Xenova/clip-vit-base-patch32', { dtype: 'fp32' })
      console.log('[moderation] loading Detoxify (Xenova/toxic-bert)...')
      toxic = await tf.pipeline('text-classification', 'Xenova/toxic-bert', { dtype: 'fp32' })
      console.log('[moderation] models loaded')
    })()
    loading.catch((err) => {
      console.error('[moderation] model load failed:', err.message)
      loading = null // allow a retry on the next request
    })
  }
  return loading
}

function isReady() {
  return Boolean(clip && toxic)
}

async function classifyText(text) {
  // toxic-bert is multi-label: top_k null returns every category with a sigmoid score.
  const results = await toxic(text, { top_k: null })
  const scores = Object.fromEntries(results.map((r) => [r.label, Number(r.score.toFixed(4))]))
  const flagged = Object.keys(scores).filter((k) => scores[k] >= DETOXIFY_THRESHOLD)
  return { flagged: flagged.length > 0, flaggedCategories: flagged, scores }
}

async function classifyImage(imageDataUrl) {
  const b64 = imageDataUrl.startsWith('data:') ? imageDataUrl.split(',', 2)[1] : imageDataUrl
  const image = await RawImage.fromBlob(new Blob([Buffer.from(b64, 'base64')]))
  // '{}' = use the label text as-is (no "This is a photo of" prefix), matching the old service.
  const results = await clip(image.rgb(), ALL_LABELS, { hypothesis_template: '{}' })
  const top = results.reduce((a, b) => (b.score > a.score ? b : a))
  return {
    isCraftArt: top.label === CRAFT_ART_LABEL,
    topLabel: top.label,
    scores: Object.fromEntries(results.map((r) => [r.label, Number(r.score.toFixed(4))])),
  }
}

// Returns { rejected, reason, details }. Throws if the models can't load or run — callers
// treat that as fail-closed (reject), never as "let it through".
async function moderate({ text, imageDataUrl }) {
  await loadModels()
  const details = {}

  if (text && text.trim()) {
    details.text = await classifyText(text)
    if (details.text.flagged) {
      return { rejected: true, reason: `text flagged: ${details.text.flaggedCategories.join(', ')}`, details }
    }
  }

  if (imageDataUrl) {
    try {
      details.image = await classifyImage(imageDataUrl)
    } catch (err) {
      return { rejected: true, reason: `could not decode image: ${err.message}`, details }
    }
    if (!details.image.isCraftArt) {
      return { rejected: true, reason: `image classified as: ${details.image.topLabel}`, details }
    }
  }

  return { rejected: false, reason: null, details }
}

module.exports = { loadModels, isReady, moderate }
