(() => {
  "use strict";

  class ContextMenu {
    constructor(element, canvas, note) {
      this.element = element;
      this.canvas = canvas;
      this.note = note;
      element.addEventListener("keydown", event => this.keydown(event));
      element.addEventListener("contextmenu", event => event.preventDefault());
      document.addEventListener("pointerdown", event => {
        if (element.hidden || element.contains(event.target)) return;
        const dismissOnCanvas = event.button === 0 && canvas.contains(event.target);
        this.close(dismissOnCanvas);
        if (dismissOnCanvas) {
          event.preventDefault();
          event.stopPropagation();
        }
      }, true);
      window.addEventListener("resize", () => this.close());
    }

    open(groups, x, y) {
      const { element } = this;
      this.invoker = element.contains(document.activeElement) ? this.invoker : this.canvas;
      const items = [];
      for (const group of groups.filter(group => group.length)) {
        if (items.length) {
          const separator = document.createElement("hr");
          separator.role = "separator";
          items.push(separator);
        }
        for (const { label, shortcut, run } of group) {
          const item = document.createElement("button");
          item.type = "button";
          item.role = "menuitem";
          item.tabIndex = -1;
          const text = document.createElement("span");
          text.textContent = label;
          item.append(text);
          if (shortcut) {
            const key = document.createElement("kbd");
            key.textContent = shortcut;
            item.append(key);
          }
          item.addEventListener("click", () => {
            this.close(true);
            try { run(); } catch (error) { this.note(error.message || String(error)); }
          });
          items.push(item);
        }
      }
      element.replaceChildren(...items);
      element.hidden = false;
      element.scrollTop = 0;
      element.style.left = Math.max(8, Math.min(x, innerWidth - element.offsetWidth - 8)) + "px";
      element.style.top = Math.max(8, Math.min(y, innerHeight - element.offsetHeight - 8)) + "px";
      element.querySelector("button")?.focus({ preventScroll: true });
    }

    close(restoreFocus = false) {
      if (this.element.hidden) return;
      this.element.hidden = true;
      if (restoreFocus) this.invoker?.focus({ preventScroll: true });
    }

    keydown(event) {
      event.stopPropagation();
      if (event.key === "Escape" || event.key === "Tab") {
        if (event.key === "Escape") event.preventDefault();
        this.close(true);
        return;
      }
      if (!["ArrowUp", "ArrowDown", "Home", "End"].includes(event.key)) return;
      event.preventDefault();
      const items = Array.from(this.element.querySelectorAll("button"));
      const current = items.indexOf(document.activeElement);
      const next = event.key === "Home" ? 0 : event.key === "End" ? items.length - 1
        : (items.length + current + (event.key === "ArrowDown" ? 1 : -1)) % items.length;
      items[next]?.focus();
    }
  }

  window.EcoContextMenu = ContextMenu;
})();
