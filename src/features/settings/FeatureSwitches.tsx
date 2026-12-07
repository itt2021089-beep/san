import { FEATURE_INFO, FEATURES, type Feature, type Features, toggleFeature } from '@/lib/features'

/** The six switches as tick boxes. Used by Settings → Features and the setup wizard. */
export function FeatureSwitches({
  value,
  onChange,
  disabled,
}: {
  value: Features
  onChange: (next: Features) => void
  disabled?: boolean
}) {
  return (
    <ul className="grid gap-3">
      {FEATURES.map((key: Feature) => {
        const info = FEATURE_INFO[key]
        const id = `feature-${key}`
        return (
          <li key={key} className="flex items-start gap-3">
            <input
              id={id}
              type="checkbox"
              className="mt-1 size-4 accent-primary"
              checked={value[key]}
              disabled={disabled}
              onChange={(e) => onChange(toggleFeature(value, key, e.target.checked))}
            />
            <label htmlFor={id} className="grid gap-0.5">
              <span className="text-sm font-medium">{info.label}</span>
              <span className="text-sm text-muted-foreground">
                {info.description}
                {info.needs && ` Needs ${FEATURE_INFO[info.needs].label}.`}
              </span>
            </label>
          </li>
        )
      })}
    </ul>
  )
}
