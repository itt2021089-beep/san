import {
  AirVent,
  BatteryCharging,
  Cable,
  Cctv,
  Computer,
  HardDrive,
  Headphones,
  Laptop,
  type LucideIcon,
  Monitor,
  Network,
  Package,
  Phone,
  Printer,
  Projector,
  Router,
  ScanLine,
  Server,
  Shield,
  Smartphone,
  Webcam,
  Wifi,
} from 'lucide-react'
import { createElement } from 'react'

/** A picture for each category, by its tag prefix; the admin can add categories, so unknown ones get a box. */
const ICONS: Record<string, LucideIcon> = {
  LAP: Laptop,
  HST: Headphones,
  DSK: Computer,
  MON: Monitor,
  ACU: AirVent,
  PRN: Printer,
  SCN: ScanLine,
  RTR: Router,
  SWT: Network,
  FWL: Shield,
  WAP: Wifi,
  SRV: Server,
  HDD: HardDrive,
  DOC: Cable,
  CAM: Webcam,
  PHN: Phone,
  MOB: Smartphone,
  UPS: BatteryCharging,
  CCT: Cctv,
  PRJ: Projector,
}

/** The category's picture, decorative: the name is always written beside it. */
export function CategoryIcon({ prefix, className }: { prefix: string; className?: string }) {
  return createElement(ICONS[prefix] ?? Package, { className, 'aria-hidden': true })
}
