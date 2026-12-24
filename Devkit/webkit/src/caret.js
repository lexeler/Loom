(() => {
    const send = value => window.webkit.messageHandlers[NAME].postMessage(JSON.stringify(value));
    const kinds = ["text", "search", "url", "email", "tel", "password", "number"];
    const pencil = document.implementation.createHTMLDocument("").createElement("canvas").getContext("2d");
    const pixels = value => parseFloat(value) || 0;
    const LONGEST = 20000;
    let last = "";
    let isWaiting = false;

    const backdrop = element => {
        for (let part = element; part; part = part.parentElement ?? part.getRootNode().host) {
            const color = getComputedStyle(part).backgroundColor;
            if (!/^rgba\(.*, 0\)$/.test(color)) return color;
        }
        return "rgb(255, 255, 255)";
    };

    const focused = () => {
        let element = document.activeElement;
        while (element?.shadowRoot?.activeElement) element = element.shadowRoot.activeElement;
        return element;
    };

    const inField = (field, style) => {
        const box = field.getBoundingClientRect(), size = pixels(style.fontSize), isLong = field.tagName === "TEXTAREA";
        const line = pixels(style.lineHeight) || size * 1.2;
        const left = box.left + field.clientLeft + pixels(style.paddingLeft), width = field.clientWidth - pixels(style.paddingLeft) - pixels(style.paddingRight);
        const before = field.type === "password" ? "" : field.value.slice(0, field.selectionStart ?? field.value.length);
        pencil.font = `${style.fontStyle} ${style.fontWeight} ${style.fontSize} ${style.fontFamily}`;
        const length = text => pencil.measureText(text).width + pixels(style.letterSpacing) * text.length;
        if (!isLong) {
            const whole = length(field.value), isRight = style.direction === "rtl" || ["right", "end"].includes(style.textAlign);
            const free = Math.max(0, width - whole), start = isRight ? free : style.textAlign === "center" ? free / 2 : 0;
            const along = style.direction === "rtl" ? width - length(before) : start + length(before) - field.scrollLeft;
            return [left + Math.min(Math.max(along, 0), width), box.top + (box.height - line) / 2, line];
        }
        if (before.length > LONGEST) return [left, box.top + field.clientTop, line];
        let row = 0, along = 0;
        for (const part of field.value.matchAll(/\n|[^\S\n]|\S+/g)) {
            const word = part[0], rest = before.length - part.index;
            if (rest < 0 || !rest && !word.trim()) break;
            if (word === "\n") [row, along] = [row + 1, 0];
            else if (along > 0 && word.trim() && along + length(word) > width) [row, along] = [row + 1, 0];
            if (word !== "\n") along += length(word.slice(0, rest));
        }
        const top = box.top + field.clientTop + pixels(style.paddingTop) + row * line - field.scrollTop;
        return [left + Math.min(along, width), Math.min(Math.max(top, box.top), box.bottom - line), line];
    };

    const inText = (element, style) => {
        const line = pixels(style.lineHeight) || pixels(style.fontSize) * 1.2, selection = getSelection();
        if (selection.rangeCount) {
            const range = selection.getRangeAt(0).cloneRange();
            range.collapse(true);
            const box = [...range.getClientRects()].pop();
            if (box?.height) return [box.left, box.top, box.height];
            const node = range.startContainer, holder = node.nodeType === 1 ? node.childNodes[range.startOffset] ?? node : node.parentElement;
            const near = holder?.getBoundingClientRect?.();
            if (near?.height) return [near.left, near.top, Math.min(near.height, line)];
        }
        const box = element.getBoundingClientRect();
        return [box.left + element.clientLeft + pixels(style.paddingLeft), box.top + element.clientTop + pixels(style.paddingTop), line];
    };

    const look = () => {
        const element = focused();
        if (!element) return null;
        if (element.tagName === "IFRAME") {
            const box = element.getBoundingClientRect();
            return { frame: [box.left + element.clientLeft, box.top + element.clientTop] };
        }
        const isField = element.tagName === "TEXTAREA" || element.tagName === "INPUT" && kinds.includes(element.type);
        if (!element.isContentEditable && (!isField || element.readOnly || element.disabled)) return null;
        const style = getComputedStyle(element);
        const [x, y, height] = isField ? inField(element, style) : inText(element, style);
        return { x, y, height, size: pixels(style.fontSize), color: style.color, fill: backdrop(element), secret: element.type === "password" };
    };

    const tell = () => {
        isWaiting = false;
        const next = { main: window === window.top, field: look() }, text = JSON.stringify(next);
        if (text === last) return;
        last = text;
        send(next);
    };

    const wait = () => {
        if (isWaiting) return;
        isWaiting = true;
        setTimeout(tell);
    };

    for (const event of ["focusin", "focusout", "input", "keyup", "pointerup", "scroll", "load"]) window.addEventListener(event, wait, { capture: true, passive: true });
    window.addEventListener("resize", wait);
    document.addEventListener("selectionchange", wait);
})();
