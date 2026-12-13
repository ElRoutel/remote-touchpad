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
	dispatcher, arg string
}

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
	return hyprctlDispatch("focuswindow", "address:"+address)
}

// listBinds returns the SUPER binds of the global submap. The returned
// hyprlandBinds are indexed by bind ID and must be used to run a bind, so
// that only dispatchers from the user's own binds are ever run.
func listBinds() (bindList, []hyprlandBind, error) {
	output, err := hyprctl("-j", "binds")
	if err != nil {
		return bindList{}, nil, err
	}
	var hyprBinds []struct {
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
	if err := json.Unmarshal(output, &hyprBinds); err != nil {
		return bindList{}, nil, err
	}
	list := bindList{Binds: []bind{}}
	var runnable []hyprlandBind
	for _, b := range hyprBinds {
		if b.Mouse || b.Submap != "" || b.Modmask&hyprlandModSuper == 0 ||
			b.Dispatcher == "" || hyprlandHiddenDispatchers[b.Dispatcher] {
			continue
		}
		var keys []string
		for _, mod := range hyprlandModNames {
			if b.Modmask&mod.mask != 0 {
				keys = append(keys, mod.name)
			}
		}
		if b.Key != "" {
			keys = append(keys, strings.ToUpper(b.Key))
		} else {
			keys = append(keys, "code:"+strconv.Itoa(b.Keycode))
		}
		label := strings.TrimSpace(b.Dispatcher + " " + b.Arg)
		if b.HasDescription && b.Description != "" {
			label = b.Description
		}
		list.Binds = append(list.Binds, bind{
			ID:    len(runnable),
			Label: label,
			Keys:  strings.Join(keys, "+"),
		})
		runnable = append(runnable, hyprlandBind{dispatcher: b.Dispatcher, arg: b.Arg})
	}
	return list, runnable, nil
}

func runBind(b hyprlandBind) error {
	args := []string{b.dispatcher}
	if b.arg != "" {
		args = append(args, b.arg)
	}
	return hyprctlDispatch(args...)
}
