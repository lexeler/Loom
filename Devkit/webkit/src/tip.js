(() => {
    const attribute = Element.prototype.getAttribute;
    let last = "";
    const title = part => part instanceof SVGElement ? [...part.children].find(child => child.localName === "title")?.textContent : attribute.call(part, "title");
    const tell = text => {
        if (text !== last) window.webkit.messageHandlers[NAME].postMessage(last = text);
    };
    window.addEventListener("mouseover", event => {
        const parts = event.composedPath().filter(part => part instanceof Element);
        tell(parts.map(title).find(text => text?.trim()) ?? "");
    }, true);
    window.addEventListener("mouseout", event => { if (!event.relatedTarget) tell(""); }, true);
})();
