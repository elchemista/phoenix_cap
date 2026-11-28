window.CAP_CUSTOM_WASM_URL ??= new URL("./wasm/cap_wasm_bg.wasm", import.meta.url).href;
window.CAP_CUSTOM_HASHWX_URL ??= new URL("./wasm/hashwx.wasm", import.meta.url).href;

await import("./cap.min.js");

if (!customElements.get("phoenix-cap")) {
  const CapWidget = customElements.get("cap-widget");

  class PhoenixCapWidget extends CapWidget {
    static observedAttributes = [...CapWidget.observedAttributes, "form"];

    constructor() {
      super();
      // LiveView handles bubbling reset events as native form resets.
      this.addEventListener("reset", event => {
        if (event.target === this) event.stopPropagation();
      });
    }

    async connectedCallback() {
      await super.connectedCallback();
      this.#associateInput();
    }

    attributeChangedCallback(name, oldValue, newValue) {
      if (name === "form") {
        this.#associateInput();
      } else {
        super.attributeChangedCallback(name, oldValue, newValue);
      }
    }

    formResetCallback() {
      this.reset();
    }

    #associateInput() {
      const input = this.querySelector('input[type="hidden"]');
      if (!input) return;

      const form = this.getAttribute("form");
      if (form === null) input.removeAttribute("form");
      else input.setAttribute("form", form);
    }
  }

  customElements.define("phoenix-cap", PhoenixCapWidget);
}
