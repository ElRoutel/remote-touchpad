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
	"os"
	"os/exec"
	"regexp"
	"sort"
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

// windowManagerAvailable reports whether open windows can be listed and
// focused. Only Hyprland is supported.
func windowManagerAvailable() bool {
	if os.Getenv("HYPRLAND_INSTANCE_SIGNATURE") == "" {
		return false
	}
	_, err := exec.LookPath("hyprctl")
	return err == nil
}

func hyprctl(args ...string) ([]byte, error) {
	ctx, cancel := context.WithTimeout(context.Background(), hyprctlTimeout)
	defer cancel()
	return exec.CommandContext(ctx, "hyprctl", args...).Output()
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
	_, err := hyprctl("dispatch", "focuswindow", "address:"+address)
	return err
}
