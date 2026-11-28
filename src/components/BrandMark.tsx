import { logoUrl } from '@/features/org/brand'
import { cn } from '@/lib/utils'

/**
 * The company's logo (Settings -> Company), or SAN's "S" mark when none is set.
 * Decorative: the company name always sits beside it.
 */
export function BrandMark({
  logoPath,
  className,
}: {
  logoPath?: string | null
  className?: string
}) {
  return (
    <img
      src={logoUrl(logoPath) ?? '/logo-mark.png'}
      alt=""
      aria-hidden
      className={cn('size-8 shrink-0 rounded-md object-contain', className)}
    />
  )
}
