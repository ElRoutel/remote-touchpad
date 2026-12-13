/*
 *    This file is part of Remote-Touchpad.
 *
 *    Remote-Touchpad is free software: you can redistribute it and/or modify
 *    it under the terms of the GNU General Public License as published by
 *    the Free Software Foundation, either version 3 of the License, or
 *    (at your option) any later version.
 */

// Haptic feedback on iOS comes from the browser's own click after a tap,
// which lands on the label of a hidden switch covering the touchpad
// (see compat.tapHaptics). This module:
//  * alternates between two switches, so a tap never toggles a switch that is
//    still animating from the tap before, which can skip its haptic;
//  * with "?debug" in the address, shows how many taps should have vibrated,
//    how many clicks iOS really sent, and the details of the taps that got no
//    click (time held, distance moved, time since the tap before).

import * as compat from "./compat.mjs";

// Wait this long for the click after a tap before counting it as missed
const CLICK_WAIT = 400; // milliseconds
const MAX_MISSES_SHOWN = 4;

export default class Haptics {
    #label;
    #inputs;
    #next = 0;
    #debugText = null;
    #expected = 0;
    #received = 0;
    #misses = [];
    #touchStart = null;
    #lastTapEnd = -Infinity;
    #pending = null;

    constructor(label) {
        this.#label = label;
        this.#inputs = label.querySelectorAll("input");
        for (const input of this.#inputs) {
            input.addEventListener("change", this.#handleChange.bind(this));
        }
        this.#label.htmlFor = this.#inputs[0].id;
        if (compat.tapHaptics && new URLSearchParams(location.search).has("debug")) {
            this.#debugText = document.getElementById("haptics-debug");
            this.#debugText.classList.remove("hidden");
            // Registered after the touchpad: it already decided whether
            // to let the browser's click through (not defaultPrevented)
            document.addEventListener("touchstart", this.#handleTouchstart.bind(this), {passive: true});
            document.addEventListener("touchend", this.#handleTouchend.bind(this), {passive: true});
            this.#label.addEventListener("click", this.#handleClick.bind(this));
            this.#render();
        }
    }

    #handleChange() {
        this.#next = (this.#next + 1) % this.#inputs.length;
        this.#label.htmlFor = this.#inputs[this.#next].id;
    }

    #handleTouchstart(event) {
        if (event.touches.length == 1) {
            const touch = event.touches[0];
            this.#touchStart = {x: touch.clientX, y: touch.clientY, time: event.timeStamp};
        } else {
            this.#touchStart = null;
        }
    }

    #handleTouchend(event) {
        if (event.touches.length != 0 || event.defaultPrevented || this.#touchStart == null ||
            event.changedTouches[0].target != this.#label) {
            return;
        }
        const touch = event.changedTouches[0];
        const tap = {
            held: Math.round(event.timeStamp - this.#touchStart.time),
            moved: Math.round(Math.hypot(touch.clientX - this.#touchStart.x,
                                         touch.clientY - this.#touchStart.y)),
            since: Math.round(event.timeStamp - this.#lastTapEnd),
        };
        this.#lastTapEnd = event.timeStamp;
        this.#touchStart = null;
        this.#expected += 1;
        this.#settlePending();
        this.#pending = {tap, timeout: setTimeout(() => this.#settlePending(), CLICK_WAIT)};
        this.#render();
    }

    #handleClick() {
        this.#received += 1;
        if (this.#pending != null) {
            clearTimeout(this.#pending.timeout);
            this.#pending = null;
        }
        this.#render();
    }

    #settlePending() {
        if (this.#pending == null) {
            return;
        }
        clearTimeout(this.#pending.timeout);
        this.#misses.unshift(this.#pending.tap);
        this.#misses.length = Math.min(this.#misses.length, MAX_MISSES_SHOWN);
        this.#pending = null;
        this.#render();
    }

    #render() {
        const lines = [`taps ${this.#expected} · clics ${this.#received}`];
        for (const miss of this.#misses) {
            const since = miss.since > 5000 ? "-" : `${miss.since}ms`;
            lines.push(`sin clic: ${miss.held}ms, ${miss.moved}px, tras ${since}`);
        }
        this.#debugText.textContent = lines.join("\n");
    }
}
