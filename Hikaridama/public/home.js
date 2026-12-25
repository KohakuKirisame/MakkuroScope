// SPDX-License-Identifier: AGPL-3.0-only
const byID = (id) => document.getElementById(id);
const zh = document.documentElement.lang === "zh-Hans";
// Keep bookmarks from the original community page and shipped app working.
function resumeCommunity() {
	if (["#interfaces", "#compatibility"].includes(location.hash)) {
		location.replace((zh ? "/zh" : "") + "/diagnostics" + location.hash);
	}
}
resumeCommunity();
window.addEventListener("hashchange", resumeCommunity);

const menu = byID("menu");
function setMenu(open) {
	menu.setAttribute("aria-expanded", String(open));
	byID("nav").classList.toggle("open", open);
	if (open) {
		byID("nav").querySelector("a").focus();
	}
}
menu.onclick = () => setMenu(menu.getAttribute("aria-expanded") !== "true");
document.addEventListener("click", (event) => {
	if (!menu.contains(event.target)) {
		setMenu(false);
	}
});
document.addEventListener("keydown", (event) => {
	if (event.key === "Escape" && menu.getAttribute("aria-expanded") === "true") {
		setMenu(false);
		menu.focus();
	}
});

for (const example of document.querySelectorAll(".example")) {
	const controls = [...example.querySelectorAll("[data-select]")];
	function select(active) {
		for (const control of controls) {
			const name = control.dataset.select;
			const selected = control === active;
			control.setAttribute("aria-expanded", String(selected));
			byID("view-" + name).hidden = byID("note-" + name).hidden = !selected;
		}
	}
	controls.forEach((control, index) => {
		control.onclick = () => select(control);
		control.onkeydown = (event) => {
			const offset = { ArrowUp: -1, ArrowDown: 1 }[event.key];
			if (!offset) {
				return;
			}
			event.preventDefault();
			const next = controls[(index + offset + controls.length) % controls.length];
			next.focus();
			select(next);
		};
	});
}

const shots = [...document.querySelectorAll("[data-shot]")];
const dialog = document.querySelector("dialog");
const zoom = dialog.querySelector(".zoom");
const image = zoom.querySelector("img");
let position = 0;
function show(index) {
	position = (index + shots.length) % shots.length;
	const original = shots[position].querySelector("img");
	image.src = original.src;
	image.alt = original.alt;
	byID("viewer-label").textContent = original.alt;
	dialog.querySelector(".viewer-nav span").textContent = position + 1 + " / " + shots.length;
	zoom.classList.remove("actual");
	zoom.scrollTo(0, 0);
}
shots.forEach((button, index) => {
	button.onclick = () => {
		show(index);
		dialog.showModal();
	};
});
function toggleZoom() {
	zoom.classList.toggle("actual");
	zoom.scrollTo(0, 0);
}
zoom.onclick = toggleZoom;
zoom.setAttribute("role", "button");
zoom.setAttribute("aria-label", zh ? "切换原始尺寸" : "Toggle full size");
zoom.onkeydown = (event) => {
	if (["Enter", " "].includes(event.key)) {
		event.preventDefault();
		toggleZoom();
	}
};
byID("close").onclick = () => dialog.close();
dialog.onclick = (event) => {
	if (event.target === dialog) {
		dialog.close();
	}
};
byID("prev").onclick = () => show(position - 1);
byID("next").onclick = () => show(position + 1);
dialog.onkeydown = (event) => {
	if (zoom.classList.contains("actual") && event.target === zoom) {
		return;
	}
	if (event.key === "ArrowLeft") {
		show(position - 1);
	}
	if (event.key === "ArrowRight") {
		show(position + 1);
	}
};
let touch;
zoom.ontouchstart = (event) => {
	touch = event.touches.length === 1 ? event.touches[0] : null;
};
zoom.ontouchend = (event) => {
	if (!touch || zoom.classList.contains("actual")) {
		return;
	}
	const end = event.changedTouches[0];
	const dx = end.clientX - touch.clientX;
	if (Math.abs(dx) > 60 && Math.abs(dx) > Math.abs(end.clientY - touch.clientY)) {
		show(position + (dx > 0 ? -1 : 1));
	}
};

const lines = [...document.querySelectorAll(".bubble span")];
let line = 0;
function anotherLine() {
	lines[line].hidden = true;
	line = (line + 1) % lines.length;
	lines[line].hidden = false;
	if (!window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
		byID("companion").animate(
			[
				{ transform: "none" },
				{ transform: "translateY(-7px) rotate(3deg)" },
				{ transform: "none" },
			],
			{ duration: 380, easing: "ease-out" },
		);
	}
}
byID("another").onclick = anotherLine;
byID("companion").onclick = anotherLine;
const feedback = byID("copied");
let timeout;
for (const button of document.querySelectorAll(".command button")) {
	button.onclick = async () => {
		const code = button.previousElementSibling;
		try {
			await navigator.clipboard.writeText(code.textContent);
			feedback.textContent = zh ? "命令已复制" : "Command copied";
		} catch {
			window.getSelection()?.selectAllChildren(code);
			feedback.textContent = zh ? "按 ⌘C 复制选中的命令" : "Press ⌘C to copy the selection";
		}
		clearTimeout(timeout);
		timeout = setTimeout(() => {
			feedback.textContent = "";
		}, 2400);
	};
}
