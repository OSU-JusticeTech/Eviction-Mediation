import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["question", "issues", "status", "submit"]

  connect() {
    this.submitTarget.disabled = true
    this.statusTarget.hidden = false
    this.refresh()
    this.submitTarget.disabled = false
    this.statusTarget.hidden = true
  }

  refresh() {
    const selected = new Map()

    for (const question of this.questionTargets) {
      const conditions = JSON.parse(question.dataset.showIf)
      const visible = Object.entries(conditions).every(([key, choices]) =>
        choices.some(choice => selected.get(key)?.includes(choice))
      )

      question.hidden = !visible
      question.disabled = !visible
      if (!visible) continue

      const unsure = question.querySelector("[data-survey-unsure]")
      if (unsure) {
        for (const input of question.querySelectorAll("[data-survey-value]")) {
          input.disabled = unsure.checked
        }
      }

      selected.set(question.dataset.key, Array.from(
        question.querySelectorAll("input:checked"), input => input.value
      ))
    }

    const issues = selected.get("issues")
    this.issuesTarget.classList.toggle("is-empty", !issues.length)
    this.issuesTarget.querySelector(".reason-multiselect__label").textContent =
      issues.length ? issues.join(", ") : "Select reason(s)"
  }

  validate(event) {
    for (const question of this.questionTargets) {
      if (question.disabled || question.dataset.requiredChoices !== "true") continue
      if (question.querySelector("input:checked")) continue

      event.preventDefault()
      const details = question.querySelector("details")
      if (details) details.open = true
      const input = question.querySelector('input[type="checkbox"]')
      input.setCustomValidity("Select at least one option.")
      input.reportValidity()
      input.setCustomValidity("")
      return
    }
  }

  updateScrollHint() {
    const panel = this.issuesTarget.querySelector(".reason-multiselect__panel")
    const hint = panel.querySelector(".reason-scroll-hint")
    const remaining = panel.scrollHeight - panel.clientHeight - panel.scrollTop
    hint.style.opacity = this.issuesTarget.open && remaining > 8 ? "1" : "0"
  }

  closeIssues() {
    if (!this.issuesTarget.open) return

    this.issuesTarget.open = false
    this.issuesTarget.querySelector("summary").focus()
  }

  closeOutside(event) {
    if (!this.issuesTarget.contains(event.target)) this.issuesTarget.open = false
  }
}
