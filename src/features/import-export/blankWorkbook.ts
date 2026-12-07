import { conditionLabels, statusLabels } from '@/lib/labels'

/** The sheet SAN hides its dropdown lists on. It is never read back as data. */
export const CHOICES_SHEET = 'Choices'

export const BLANK_ROWS = 500

export type BlankLists = {
  categories: string[]
  departments: string[]
  /** The company's staff ID label: NIC, Employee no, Passport no or Staff ID. */
  staffIdLabel: string
}

/** Asset columns, in words the matching screen recognises by itself. */
export function blankAssetColumns(staffIdLabel: string): string[] {
  return [
    'Asset tag',
    'Category',
    'Make',
    'Model',
    'Serial number',
    'Status',
    'Condition',
    'Assigned to',
    staffIdLabel,
    'Department',
    'Date assigned',
    'Specification',
    'Purchase date',
    'Price',
    'Supplier',
    'Invoice no',
    'Warranty until',
    'Notes',
  ]
}

export function blankPeopleColumns(staffIdLabel: string): string[] {
  return ['Name', staffIdLabel, 'Department', 'Job title', 'Phone']
}

/**
 * An empty workbook to fill in, for a company with no spreadsheet yet. Category, status,
 * condition and department are dropdowns of this company's own lists, so nothing is misspelt.
 * The Asset tag column can stay empty: SAN gives each row a tag on import.
 */
export async function buildBlankWorkbook(lists: BlankLists): Promise<ArrayBuffer> {
  const { default: ExcelJS } = await import('exceljs')
  const wb = new ExcelJS.Workbook()
  wb.created = new Date()

  const choices: [string, string[]][] = [
    ['Category', lists.categories],
    // In the company's own words (Settings → Wording); import reads them back.
    ['Status', Object.values(statusLabels())],
    ['Condition', Object.values(conditionLabels())],
    ['Department', lists.departments],
  ]
  const ref = (name: string) => {
    const i = choices.findIndex(([n]) => n === name)
    const col = String.fromCharCode(65 + i)
    return `${CHOICES_SHEET}!$${col}$2:$${col}$${Math.max(2, choices[i][1].length + 1)}`
  }

  const addSheet = (name: string, columns: string[], dropdowns: Record<string, string>) => {
    const ws = wb.addWorksheet(name, { views: [{ state: 'frozen', ySplit: 1 }] })
    ws.addRow(columns)
    ws.getRow(1).font = { bold: true }
    columns.forEach((title, i) => {
      ws.getColumn(i + 1).width = Math.max(title.length + 4, 14)
      const list = dropdowns[title]
      if (!list) return
      for (let r = 2; r <= BLANK_ROWS + 1; r++) {
        ws.getCell(r, i + 1).dataValidation = {
          type: 'list',
          allowBlank: true,
          formulae: [list],
          showErrorMessage: true,
          errorTitle: title,
          error: 'Pick one from the list. New ones are added in SAN, under Settings.',
        }
      }
    })
  }

  addSheet('Assets', blankAssetColumns(lists.staffIdLabel), {
    Category: ref('Category'),
    Status: ref('Status'),
    Condition: ref('Condition'),
    Department: ref('Department'),
  })
  addSheet('People', blankPeopleColumns(lists.staffIdLabel), { Department: ref('Department') })

  const hidden = wb.addWorksheet(CHOICES_SHEET, { state: 'veryHidden' })
  choices.forEach(([title, values], i) => {
    hidden.getCell(1, i + 1).value = title
    values.forEach((v, r) => {
      hidden.getCell(r + 2, i + 1).value = v
    })
  })

  return (await wb.xlsx.writeBuffer()) as ArrayBuffer
}
