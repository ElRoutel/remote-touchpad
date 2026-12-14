/*
 *    Copyright (c) 2026 Remote-Touchpad contributors
 *
 *    This file is part of Remote-Touchpad.
 *
 *    Remote-Touchpad is free software: you can redistribute it and/or modify
 *    it under the terms of the GNU General Public License as published by
 *    the Free Software Foundation, either version 3 of the License, or
 *    (at your option) any later version.
 *
 *    Remote-Touchpad is distributed in the hope that it will be useful,
 *    but WITHOUT ANY WARRANTY; without even the implied warranty of
 *    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *    GNU General Public License for more details.
 *
 *    You should have received a copy of the GNU General Public License
 *    along with Remote-Touchpad.  If not, see <http://www.gnu.org/licenses/>.
 */

package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"os"
	"os/exec"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

const hyprctlTimeout = 2 * time.Second

var windowAddressRegexp = regexp.MustCompile(`^0x[0-9a-f]{1,16}$`)

type window struct {
	Address   string `json:"address"`
	Class     string `json:"class"`
	Title     string `json:"title"`
	Workspace string `json:"workspace"`
	Focused   bool   `json:"focused"`
}

type windowList struct {
	Windows []window `json:"windows"`
}

type bind struct {
	ID    int    `json:"id"`
	Label string `json:"label"`
	Keys  string `json:"keys"`
}

type errorMessage struct {
	Error string `json:"error"`
}

type bindList struct {
	Binds []bind `json:"binds"`
}

// hyprlandBind is a bind from "hyprctl binds" that can be run from the page.
type hyprlandBind struct {
	dispatcher, arg, key string
	modmask, keycode     int
	// luaRef is set for binds from a Lua config (Hyprland 0.53 and newer),
	// where "arg" is the Lua registry reference of the bound function.
	luaRef int
}

// Lua configs show bound dispatchers as "HL.Dispatcher(name)" and bound
// Lua functions as "function: 0x...".
var luaDispatcherRegexp = regexp.MustCompile(`^HL\.Dispatcher\(([a-z_]+)\)$`)

const hyprlandModSuper = 64

var hyprlandModNames = []struct {
	mask int
	name string
}{
	{64, "SUPER"}, {4, "CTRL"}, {8, "ALT"}, {1, "SHIFT"},
	{2, "CAPS"}, {16, "MOD2"}, {32, "MOD3"}, {128, "MOD5"},
}

// Dispatchers that are not offered on the page, because they end the
// session or need the keyboard afterwards
var hyprlandHiddenDispatchers = map[string]bool{
	"exit":   true,
	"submap": true,
}

// hyprlandAvailable reports whether windows and binds can be used.
func hyprlandAvailable() bool {
	if os.Getenv("HYPRLAND_INSTANCE_SIGNATURE") == "" {
		return false
	}
	_, err := exec.LookPath("hyprctl")
	return err == nil
}

// hyprlandIsLua reports whether Hyprland uses the Lua config, where
// "hyprctl dispatch" takes Lua code instead of the old dispatcher syntax.
// It is checked once, on first use.
var hyprlandIsLua = sync.OnceValue(func() bool {
	answer, err := hyprlandRepl("return 1")
	isLua := err == nil && strings.TrimSpace(answer) == "1"
	log.Printf("hyprland: Lua config: %v", isLua)
	return isLua
})

// hyprlandRepl runs Lua code in Hyprland and returns what it returns.
func hyprlandRepl(code string) (string, error) {
	output, err := hyprctl("repl", code)
	return string(output), err
}

// hyprlandLuaDetails returns, for each Lua registry reference, the first
// value captured by the bound function, like the command of exec_cmd or
// the workspace of a focus dispatcher. It is only used for labels, so
// errors give an empty map.
func hyprlandLuaDetails(refs []int) map[int]string {
	details := map[int]string{}
	if len(refs) == 0 {
		return details
	}
	ids := make([]string, len(refs))
	for i, ref := range refs {
		ids[i] = strconv.Itoa(ref)
	}
	code := `return (function() local r, o = debug.getregistry(), {}
for _, id in ipairs({` + strings.Join(ids, ",") + `}) do
local f, v = r[id], nil
if type(f) == "function" then local _, u = debug.getupvalue(f, 1); v = u end
if type(v) == "string" or type(v) == "number" then
o[#o + 1] = id .. "=" .. tostring(v):gsub("%s+", " ") end end
return "RT\n" .. table.concat(o, "\n") end)()`
	answer, err := hyprlandRepl(strings.ReplaceAll(code, "\n", " "))
	if err != nil || !strings.HasPrefix(answer, "RT") {
		return details
	}
	for _, line := range strings.Split(answer, "\n")[1:] {
		id, value, ok := strings.Cut(line, "=")
		if ref, err := strconv.Atoi(id); ok && err == nil {
			details[ref] = strings.TrimSpace(value)
		}
	}
	return details
}

func hyprctl(args ...string) ([]byte, error) {
	ctx, cancel := context.WithTimeout(context.Background(), hyprctlTimeout)
	defer cancel()
	output, err := exec.CommandContext(ctx, "hyprctl", args...).CombinedOutput()
	if err != nil {
		return output, fmt.Errorf("hyprctl %s: %w: %s",
			strings.Join(args, " "), err, strings.TrimSpace(string(output)))
	}
	return output, nil
}

// hyprctlDispatch runs a dispatcher. hyprctl exits successfully even when
// the dispatcher fails, so its answer is checked as well.
func hyprctlDispatch(args ...string) error {
	args = append([]string{"dispatch"}, args...)
	log.Printf("hyprland: hyprctl %s", strings.Join(args, " "))
	output, err := hyprctl(args...)
	if err != nil {
		return err
	}
	if answer := strings.TrimSpace(string(output)); answer != "ok" {
		return fmt.Errorf("hyprctl %s: %s", strings.Join(args, " "), answer)
	}
	return nil
}

func listWindows() (windowList, error) {
	output, err := hyprctl("-j", "clients")
	if err != nil {
		return windowList{}, err
	}
	var clients []struct {
		Address   string `json:"address"`
		Mapped    bool   `json:"mapped"`
		Hidden    bool   `json:"hidden"`
		Class     string `json:"class"`
		Title     string `json:"title"`
		Workspace struct {
			ID   int    `json:"id"`
			Name string `json:"name"`
		} `json:"workspace"`
		FocusHistoryID int `json:"focusHistoryID"`
	}
	if err := json.Unmarshal(output, &clients); err != nil {
		return windowList{}, err
	}
	sort.SliceStable(clients, func(i, j int) bool {
		return clients[i].Workspace.ID < clients[j].Workspace.ID
	})
	list := windowList{Windows: []window{}}
	for _, client := range clients {
		if !client.Mapped || client.Hidden || !windowAddressRegexp.MatchString(client.Address) {
			continue
		}
		list.Windows = append(list.Windows, window{
			Address:   client.Address,
			Class:     client.Class,
			Title:     client.Title,
			Workspace: client.Workspace.Name,
			Focused:   client.FocusHistoryID == 0,
		})
	}
	return list, nil
}

func focusWindow(address string) error {
	if !windowAddressRegexp.MatchString(address) {
		return errors.New("invalid window address")
	}
	if hyprlandIsLua() {
		return hyprctlDispatch(fmt.Sprintf(`hl.dsp.focus({ window = "address:%s" })`, address))
	}
	return hyprctlDispatch("focuswindow", "address:"+address)
}

type hyprctlBind struct {
	Mouse          bool   `json:"mouse"`
	Modmask        int    `json:"modmask"`
	Submap         string `json:"submap"`
	Key            string `json:"key"`
	Keycode        int    `json:"keycode"`
	HasDescription bool   `json:"has_description"`
	Description    string `json:"description"`
	Dispatcher     string `json:"dispatcher"`
	Arg            string `json:"arg"`
}

// readBinds returns the SUPER binds of the global submap that may be run
// from the page, and the label of each.
func readBinds(withDetails bool) ([]hyprlandBind, []string, error) {
	output, err := hyprctl("-j", "binds")
	if err != nil {
		return nil, nil, err
	}
	var hyprBinds []hyprctlBind
	if err := json.Unmarshal(output, &hyprBinds); err != nil {
		return nil, nil, err
	}
	var binds []hyprlandBind
	var labels []string
	var described []bool
	var luaRefs []int
	for _, b := range hyprBinds {
		if b.Mouse || b.Submap != "" || b.Modmask&hyprlandModSuper == 0 || b.Dispatcher == "" {
			continue
		}
		name, label := b.Dispatcher, strings.TrimSpace(b.Dispatcher+" "+b.Arg)
		luaRef := 0
		if m := luaDispatcherRegexp.FindStringSubmatch(b.Dispatcher); m != nil {
			name, label = m[1], strings.ReplaceAll(m[1], "_", " ")
		} else if strings.HasPrefix(b.Dispatcher, "function:") {
			name, label = "", "Lua function"
		}
		if name != b.Dispatcher {
			ref, err := strconv.Atoi(b.Arg)
			if err != nil || ref <= 0 {
				continue
			}
			luaRef = ref
			luaRefs = append(luaRefs, ref)
		}
		if hyprlandHiddenDispatchers[name] {
			continue
		}
		if b.HasDescription && b.Description != "" {
			label = b.Description
		}
		binds = append(binds, hyprlandBind{dispatcher: b.Dispatcher, arg: b.Arg,
			key: b.Key, modmask: b.Modmask, keycode: b.Keycode, luaRef: luaRef})
		labels = append(labels, label)
		described = append(described, b.HasDescription && b.Description != "")
	}
	if !withDetails {
		return binds, labels, nil
	}
	details := hyprlandLuaDetails(luaRefs)
	for i, b := range binds {
		if detail := details[b.luaRef]; b.luaRef != 0 && detail != "" && !described[i] {
			if strings.HasPrefix(b.dispatcher, "HL.Dispatcher(exec_") {
				labels[i] = detail
			} else {
				labels[i] += " " + detail
			}
		}
	}
	return binds, labels, nil
}

// newWorkspace switches to the workspace after the highest numbered one,
// which Hyprland creates.
func newWorkspace() error {
	output, err := hyprctl("-j", "workspaces")
	if err != nil {
		return err
	}
	var workspaces []struct {
		ID int `json:"id"`
	}
	if err := json.Unmarshal(output, &workspaces); err != nil {
		return err
	}
	last := 0
	for _, w := range workspaces {
		last = max(last, w.ID) // special workspaces have negative IDs
	}
	next := strconv.Itoa(last + 1)
	if hyprlandIsLua() {
		return hyprctlDispatch(fmt.Sprintf(`hl.dsp.focus({ workspace = "%s" })`, next))
	}
	return hyprctlDispatch("workspace", next)
}

// switchWorkspace moves to the next or previous open workspace on the
// focused monitor, like swiping between spaces on a Mac trackpad.
func switchWorkspace(next bool) error {
	target := "e-1"
	if next {
		target = "e+1"
	}
	if hyprlandIsLua() {
		return hyprctlDispatch(fmt.Sprintf(`hl.dsp.focus({ workspace = "%s" })`, target))
	}
	return hyprctlDispatch("workspace", target)
}

// toggleFullscreen toggles fullscreen on the active window.
func toggleFullscreen() error {
	if hyprlandIsLua() {
		return hyprctlDispatch("hl.dsp.window.fullscreen()")
	}
	return hyprctlDispatch("fullscreen", "0")
}

// Zoom factors around the cursor, stepped through by zoom
var hyprlandZoomSteps = []float64{1, 1.5, 2, 3, 4}

// zoom changes Hyprland's zoom around the cursor by one step.
func zoom(zoomIn bool) error {
	output, err := hyprctl("-j", "getoption", "cursor:zoom_factor")
	if err != nil {
		return err
	}
	var option struct {
		Float *float64 `json:"float"`
	}
	if err := json.Unmarshal(output, &option); err != nil || option.Float == nil {
		return fmt.Errorf("reading cursor:zoom_factor: %s", strings.TrimSpace(string(output)))
	}
	current := *option.Float
	next := current
	if zoomIn {
		for _, step := range hyprlandZoomSteps {
			if step > current+0.01 {
				next = step
				break
			}
		}
	} else {
		for i := len(hyprlandZoomSteps) - 1; i >= 0; i-- {
			if hyprlandZoomSteps[i] < current-0.01 {
				next = hyprlandZoomSteps[i]
				break
			}
		}
	}
	if next == current {
		return nil
	}
	value := strconv.FormatFloat(next, 'f', -1, 64)
	var args []string
	if hyprlandIsLua() {
		args = []string{"eval", fmt.Sprintf("hl.config({ cursor = { zoom_factor = %s } })", value)}
	} else {
		args = []string{"keyword", "cursor:zoom_factor", value}
	}
	log.Printf("hyprland: hyprctl %s", strings.Join(args, " "))
	output, err = hyprctl(args...)
	if err != nil {
		return err
	}
	if answer := strings.TrimSpace(string(output)); answer != "ok" {
		return fmt.Errorf("hyprctl %s: %s", strings.Join(args, " "), answer)
	}
	return nil
}

// listBinds returns the binds shown on the page. The returned
// hyprlandBinds are indexed by bind ID and must be used to run a bind, so
// that only the user's own binds are ever run.
func listBinds() (bindList, []hyprlandBind, error) {
	binds, labels, err := readBinds(true)
	if err != nil {
		return bindList{}, nil, err
	}
	list := bindList{Binds: []bind{}}
	for i, b := range binds {
		var keys []string
		for _, mod := range hyprlandModNames {
			if b.modmask&mod.mask != 0 {
				keys = append(keys, mod.name)
			}
		}
		if b.key != "" {
			keys = append(keys, strings.ToUpper(b.key))
		} else {
			keys = append(keys, "code:"+strconv.Itoa(b.keycode))
		}
		list.Binds = append(list.Binds, bind{
			ID:    i,
			Label: labels[i],
			Keys:  strings.Join(keys, "+"),
		})
	}
	return list, binds, nil
}

func runBind(b hyprlandBind) error {
	if b.luaRef != 0 {
		// A Lua bind is run by its registry reference. References are
		// reused after a config reload, so check that the bind still exists.
		current, _, err := readBinds(false)
		if err != nil {
			return err
		}
		found := false
		for _, c := range current {
			if c == b {
				found = true
				break
			}
		}
		if !found {
			return errors.New("this shortcut changed in your config, reopen the panel")
		}
		return hyprctlDispatch(fmt.Sprintf("debug.getregistry()[%d]", b.luaRef))
	}
	args := []string{b.dispatcher}
	if b.arg != "" {
		args = append(args, b.arg)
	}
	return hyprctlDispatch(args...)
}
