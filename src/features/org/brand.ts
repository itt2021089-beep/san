import { supabase } from '@/lib/supabase'

/** Public URL of a logo in the public `branding` bucket, or null for SAN's own mark. */
export function logoUrl(path: string | null | undefined): string | null {
  if (!path) return null
  return supabase.storage.from('branding').getPublicUrl(path).data.publicUrl
}

/** '#2563eb' -> the primary colour CSS variables, with readable text on top. */
export function applyMainColour(hex: string | null | undefined) {
  if (!hex || !/^#[0-9a-f]{6}$/i.test(hex)) return
  const root = document.documentElement.style
  root.setProperty('--primary', hex)
  root.setProperty('--ring', hex)
  root.setProperty('--primary-foreground', textOn(hex))
}

/** Black or white, whichever reads better on the colour (WCAG relative luminance). */
export function textOn(hex: string): string {
  const lin = (i: number) => {
    const c = parseInt(hex.slice(i, i + 2), 16) / 255
    return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4
  }
  const l = 0.2126 * lin(1) + 0.7152 * lin(3) + 0.0722 * lin(5)
  return (l + 0.05) / 0.05 > 1.05 / (l + 0.05) ? '#111827' : '#ffffff'
}
