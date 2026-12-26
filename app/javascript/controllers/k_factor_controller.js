import { Controller } from "@hotwired/stimulus"

// New K-factor for the engine monitor's fuel flow:
// monitor's gallons × current K-factor ÷ gallons at the pump.
export default class extends Controller {
  static targets = [ "current", "burned", "used", "result", "change" ]

  connect() { this.update() }

  update() {
    const [ current, burned, used ] = [ this.currentTarget, this.burnedTarget, this.usedTarget ].map((input) => parseFloat(input.value))
    const valid = [ current, burned, used ].every((n) => n > 0)
    const next = valid ? current * burned / used : 0
    this.resultTarget.textContent = valid ? String(Number(next.toFixed(current >= 1000 ? 0 : 2))) : "—"
    const percent = burned > 0 && used > 0 ? (burned / used - 1) * 100 : 0
    this.changeTarget.textContent = percent ? `(${percent > 0 ? "+" : "−"}${Math.abs(percent).toFixed(1)}%)` : ""
  }
}
