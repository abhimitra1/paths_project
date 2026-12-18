import { useEffect, useState } from 'react'
import './AiGenerationLoading.css'

// Cross sections of an illustrative ceramic vessel, from foot to rim.
const RINGS = [44, 47, 56, 72, 90, 106, 115, 118, 115, 105, 90, 74, 63, 60, 65]
const GLAZES = [
  { name: 'Terracotta', color: '#d28256' },
  { name: 'Celadon', color: '#7ab7a5' },
  { name: 'Indigo', color: '#829cdb' },
]

export default function AiGenerationLoading({ title, status, progress, estimated = false, sourceUrl }) {
  const [glaze, setGlaze] = useState(GLAZES[0])
  const [angle, setAngle] = useState(18)
  const [startedAt] = useState(() => Date.now())
  const [elapsed, setElapsed] = useState(0)

  useEffect(() => {
    const timer = setInterval(() => setElapsed(Math.floor((Date.now() - startedAt) / 1000)), 1000)
    return () => clearInterval(timer)
  }, [startedAt])

  const percent = Number.isFinite(progress) ? Math.max(0, Math.min(100, progress)) : null
  const elapsedLabel = `${Math.floor(elapsed / 60)}:${String(elapsed % 60).padStart(2, '0')}`

  return (
    <section className="ai-generation">
      <div className="ai-generation__stage" style={{ '--glaze': glaze.color }}>
        <div className="ai-generation__stage-header">
          <span>Explore a sample vessel</span>
          <span className="ai-generation__live"><span aria-hidden="true" /> In progress</span>
        </div>
        {sourceUrl && (
          <figure className="ai-generation__source">
            <img src={sourceUrl} alt="Your original craft" />
            <figcaption>Source</figcaption>
          </figure>
        )}
        <div className="ai-generation__scene" aria-hidden="true">
          <div className="ai-generation__platform" />
          <div className="ai-generation__vessel" style={{ '--tilt': `${angle}deg` }}>
            {RINGS.map((width, index) => (
              <span
                className="ai-generation__ring"
                key={index}
                style={{ '--diameter': `${width}px`, '--height': `${54 - index * 8}px`, '--delay': `${index * -0.13}s` }}
              />
            ))}
          </div>
          <div className="ai-generation__scan" />
        </div>
        <div className="ai-generation__controls">
          <label className="ai-generation__tilt">
            Tilt
            <input type="range" min="-45" max="65" value={angle} onChange={(event) => setAngle(Number(event.target.value))} />
          </label>
          <div className="ai-generation__glazes" role="group" aria-label="Sample vessel glaze">
            {GLAZES.map((option) => (
              <button
                key={option.name}
                type="button"
                className="ai-generation__glaze"
                style={{ '--swatch': option.color }}
                aria-label={option.name}
                aria-pressed={glaze.name === option.name}
                title={option.name}
                onClick={() => setGlaze(option)}
              />
            ))}
          </div>
        </div>
      </div>

      <div className="ai-generation__details">
        <div className="ai-generation__heading">
          <div>
            <h2>{title}</h2>
            <p role="status">{status}</p>
          </div>
          {percent !== null && <strong>{percent}%</strong>}
        </div>
        <div
          className={`ai-generation__progress ${percent === null ? 'ai-generation__progress--indeterminate' : ''}`}
          role="progressbar"
          aria-label={estimated ? 'Estimated generation progress' : 'Generation progress'}
          aria-valuemin={0}
          aria-valuemax={100}
          aria-valuenow={percent ?? undefined}
        >
          <span style={percent === null ? undefined : { width: `${percent}%` }} />
        </div>
        <div className="ai-generation__meta">
          <span>{percent === null ? 'Please keep this page open' : estimated ? 'Estimated progress' : 'Generation progress'}</span>
          <span>Elapsed {elapsedLabel}</span>
        </div>
      </div>
    </section>
  )
}
