
(() => {
  "use strict";

  class CommandSuggestions {
    constructor(input, list, commands, aliases) {
      this.input = input;
      this.list = list;
      this.commands = Object.entries(commands);
      this.aliases = aliases;
      this.rows = [];
      this.active = 0;
      input.addEventListener("input", () => this.update());
      input.addEventListener("blur", () => this.hide());
    }

    update() {
      const raw = this.input.value.trim();
      if (this.input.dataset.literal === "true" || !raw.startsWith("/")) { this.hide(); return; }
      const value = raw.slice(1).toUpperCase();
      if (!/^[A-Z]*$/.test(value)) { this.hide(); return; }
      this.rows = this.commands
        .map(([code, [label]], order) => {
          const alias = value ? Object.keys(this.aliases).find(word => this.aliases[word] === code && word.startsWith(value)) : undefined;
          let score = 4;
          if (!value) score = 1;
          else if (code === value || alias === value) score = 0;
          else if (code.startsWith(value)) score = 1;
          else if (alias) score = 2;
          else if (label.toUpperCase().startsWith(value)) score = 3;
          return { code, label, alias, score, order };
        })
        .filter(row => row.score < 4)
        .sort((a, b) => a.score - b.score || a.order - b.order)
        .slice(0, 8);
      if (!this.rows.length) { this.hide(); return; }
      this.list.replaceChildren(...this.rows.map((row, index) => {
        const option = document.createElement("div");
        option.id = "command-option-" + index;
        option.role = "option";
        const code = document.createElement("strong");
        code.textContent = "/" + row.code;
        const info = document.createElement("span");
        info.textContent = row.label;
        option.append(code, info);
        if (row.alias) {
          const alias = document.createElement("small");
          alias.textContent = row.alias;
          option.append(alias);
        }
        option.addEventListener("pointerenter", () => this.highlight(index));
        option.addEventListener("pointerdown", event => {
          event.preventDefault();
          this.highlight(index);
          this.input.value = "/" + this.rows[index].code;
          this.hide();
          this.input.focus();
          this.input.dispatchEvent(new KeyboardEvent("keydown", { key:"Enter", bubbles:true, cancelable:true }));
        });
        return option;
      }));
      this.list.hidden = false;
      this.input.setAttribute("aria-expanded", "true");
      this.highlight(0);
    }

    highlight(index) {
      this.active = (index + this.rows.length) % this.rows.length;
      Array.from(this.list.children).forEach((row, item) => {
        row.setAttribute("aria-selected", String(item === this.active));
      });
      this.input.setAttribute("aria-activedescendant", this.list.children[this.active].id);
    }

    choose(event) {
      if (this.list.hidden) return false;
      if (event.key === "ArrowDown" || event.key === "ArrowUp") {
        this.highlight(this.active + (event.key === "ArrowDown" ? 1 : -1));
      } else if (event.key === "Tab" || event.key === "Enter") {
        this.input.value = "/" + this.rows[this.active].code;
        this.hide();
        if (event.key === "Enter") return false;
      } else if (event.key === "Escape") {
        this.hide();
      } else {
        return false;
      }
      event.preventDefault();
      return true;
    }

    hide() {
      this.list.hidden = true;
      this.input.setAttribute("aria-expanded", "false");
      this.input.removeAttribute("aria-activedescendant");
    }
  }

  window.EcoCommandSuggestions = CommandSuggestions;
})();
