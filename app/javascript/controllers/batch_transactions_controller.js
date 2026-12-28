import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["rowsContainer", "template", "summary"]

  rowIndex = 0

  connect() {
    this.rowIndex = this.rowsContainerTarget.querySelectorAll("[data-batch-row]").length
    this.updateSummary()
  }

  addRow() {
    const html = this.templateTarget.innerHTML.replace(/__INDEX__/g, String(this.rowIndex))
    this.rowIndex += 1
    this.rowsContainerTarget.insertAdjacentHTML("beforeend", html)
    this.updateSummary()
  }

  duplicateLastRow() {
    const rows = this.rowsContainerTarget.querySelectorAll("[data-batch-row]")
    if (rows.length === 0) {
      this.addRow()
      return
    }
    const last = rows[rows.length - 1]
    this.addRow()
    const created = this.rowsContainerTarget.querySelectorAll("[data-batch-row]")[rows.length]
    const copyFields = ["nature", "account_id", "date", "category_id"]
    copyFields.forEach((field) => {
      const src = last.querySelector(`[data-field="${field}"]`)
      const dst = created.querySelector(`[data-field="${field}"]`)
      if (src && dst) dst.value = src.value
    })
    this.updateSummary()
  }

  removeRow(event) {
    const rows = this.rowsContainerTarget.querySelectorAll("[data-batch-row]")
    if (rows.length <= 1) return
    const row = event.target.closest("[data-batch-row]")
    if (row) row.remove()
    this.updateSummary()
  }

  updateSummary() {
    if (!this.hasSummaryTarget) return
    const rows = this.rowsContainerTarget.querySelectorAll("[data-batch-row]")
    let expenseCount = 0
    let incomeCount = 0
    let expenseSum = 0
    let incomeSum = 0

    rows.forEach((row) => {
      const amtInput = row.querySelector('[data-field="amount"]')
      const natureInput = row.querySelector('[data-field="nature"]')
      const raw = amtInput ? parseFloat(amtInput.value.replace(/,/g, "")) : NaN
      if (!isNaN(raw) && raw > 0) {
        if (natureInput && natureInput.value === "inflow") {
          incomeCount += 1
          incomeSum += raw
        } else {
          expenseCount += 1
          expenseSum += raw
        }
      }
    })

    this.summaryTarget.textContent =
      `Ready: ${expenseCount} expense(s) (${expenseSum.toFixed(2)}) · ${incomeCount} income(s) (${incomeSum.toFixed(2)})`
  }
}
