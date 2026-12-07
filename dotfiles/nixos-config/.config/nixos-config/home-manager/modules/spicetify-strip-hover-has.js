// Spotify's CSS has ~50 selectors like `X:has(... :hover)` or `X:has(:focus-visible)`.
// Each one makes Chromium recheck X whenever hover or focus changes anywhere under it,
// so moving the mouse restyled most of the page. Removing them cut the worst hover
// stalls on the home page from ~215 ms to ~170 ms. Only those selectors go: the rest
// of a selector list stays. Route stylesheets load later, so new ones are handled too.
(function stripHoverHas() {
	const bad = /:has\([^)]*:(hover|focus)/;
	const strip = list => {
		for (let i = list.cssRules.length - 1; i >= 0; i--) {
			const rule = list.cssRules[i];
			if (!rule.selectorText || !bad.test(rule.selectorText)) {
				if (rule.cssRules) strip(rule);
				continue;
			}
			// split the selector list on top-level commas
			const text = rule.selectorText, keep = [];
			let depth = 0, start = 0;
			for (let j = 0; j <= text.length; j++) {
				const c = text[j];
				if (c === "(" || c === "[") depth++;
				else if (c === ")" || c === "]") depth--;
				else if ((c === "," && !depth) || j === text.length) {
					const s = text.slice(start, j);
					if (!bad.test(s)) keep.push(s);
					start = j + 1;
				}
			}
			if (keep.length) rule.selectorText = keep.join(",");
			else list.deleteRule(i);
		}
	};
	const sheet = s => {
		try {
			strip(s);
		} catch {} // no sheet yet, or a cross-origin one that can't be read
	};
	for (const s of document.styleSheets) sheet(s);
	new MutationObserver(records => {
		for (const r of records)
			for (const n of r.addedNodes)
				if (n.nodeName === "LINK") n.addEventListener("load", () => sheet(n.sheet), { once: true });
				else if (n.nodeName === "STYLE") sheet(n.sheet);
	}).observe(document.head, { childList: true });
})();
