/* global document, MutationObserver */
import { refresh } from "./motion/motion.js";
import { mount } from "./moments/moments.js";

let currentHero;
let currentMoment;

function refreshPage() {
  const hero = document.querySelector("main .hero[data-enter]");
  if (currentHero !== hero) {
    currentHero = hero;
    refresh();
  }

  const moment = hero?.querySelector("[data-moment]");
  if (currentMoment === moment) return;
  currentMoment?.__moment?.destroy?.();
  currentMoment = moment;
  if (moment) void mount(moment).catch(() => moment.classList.add("mo-safe"));
}

refreshPage();
new MutationObserver(refreshPage).observe(document.body, { childList: true, subtree: true });
