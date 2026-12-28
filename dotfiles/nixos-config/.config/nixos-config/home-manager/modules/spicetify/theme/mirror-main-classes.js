// Mirror #main's classes (Comfy's settings) onto <html> for the slimmed app.css
(function mirrorMainClasses() {
	const main = document.getElementById("main");
	if (!main) return setTimeout(mirrorMainClasses, 100);
	const root = document.documentElement;
	const sync = () => {
		root.classList.remove(...[...root.classList].filter(c => c.startsWith("comfy-main-")));
		root.classList.add(...[...main.classList].map(c => "comfy-main-" + c));
	};
	sync();
	new MutationObserver(sync).observe(main, { attributes: true, attributeFilter: ["class"] });
})();
