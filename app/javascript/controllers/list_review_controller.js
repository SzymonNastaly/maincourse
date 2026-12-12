import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["row", "count", "submit", "review", "existing", "heading", "group",
                    "cancel", "back", "all", "removal", "removed"]
  static values = { due: String }

  connect() {
    this.update()
  }

  update() {
    const count = this.rowTargets.filter(row => row.querySelector("input").checked).length
    this.countTarget.textContent = count
    this.submitTarget.disabled = count === 0
  }

  // Keep the exact rows being reviewed while a collaborator changes the list.
  preserve(event) {
    if (this.element.open && event.target.action === "refresh") event.preventDefault()
  }

  submit(event) {
    if (this.reviewTarget.hidden || !this.dueValue || Date.now() <= Date.parse(this.dueValue)) return

    event.preventDefault()
    this.reviewTarget.hidden = this.cancelTarget.hidden = true
    this.existingTarget.hidden = this.backTarget.hidden = false
    this.headingTarget.focus()
  }

  back() {
    if (this.existingTarget.hidden) return this.element.close()
    this.reset()
    this.submitTarget.focus()
  }

  reset() {
    this.reviewTarget.hidden = this.cancelTarget.hidden = false
    this.existingTarget.hidden = this.backTarget.hidden = true
    this.mark(this.groupTargets, false)
  }

  toggleAll() {
    this.mark(this.groupTargets, this.allTarget.ariaPressed !== "true")
  }

  toggle(event) {
    const group = event.currentTarget.closest("[data-list-review-target=group]")
    this.mark([group], group.querySelector("fieldset").disabled)
  }

  mark(groups, removing) {
    // Disabled fieldsets keep unmarked IDs out of the form.
    for (const group of groups) {
      group.querySelector("fieldset").disabled = !removing
      group.querySelector("button").ariaPressed = String(removing)
    }
    const count = this.existingTarget.querySelectorAll("fieldset:enabled input").length
    this.allTarget.ariaPressed = String(!this.existingTarget.querySelector("fieldset:disabled"))
    this.removalTarget.hidden = count === 0
    this.removedTarget.textContent = count
  }
}
