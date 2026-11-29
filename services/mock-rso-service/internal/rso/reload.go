package rso

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"os"
	"strings"
	"sync"
	"time"

	"github.com/SaswatM-62/FriendlyFire/services/mock-rso-service/internal/lookup"
)

// PlayerList holds the current test players. The Reloader replaces them while the
// handler reads them, so a new tester can link without a restart.
type PlayerList struct {
	mu      sync.RWMutex
	players []Player
}

// NewPlayerList starts with these players.
func NewPlayerList(players []Player) *PlayerList {
	return &PlayerList{players: players}
}

// Players returns the current list. Callers must not change it.
func (l *PlayerList) Players() []Player {
	l.mu.RLock()
	defer l.mu.RUnlock()
	return l.players
}

// Set replaces the list.
func (l *PlayerList) Set(players []Player) {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.players = players
}

// errNoAPIKey is lookUp's reason when there's nothing to look a PUUID up with.
var errNoAPIKey = errors.New("no puuid, and HENRIKDEV_API_KEY isn't set to look it up")

// knownAccounts answers for the players already loaded from their PUUID and region, so a
// reload only asks HenrikDev about Riot IDs that are new to the list.
type knownAccounts struct {
	known map[string]lookup.Account
	next  AccountLookup
}

// KnownAccounts looks a Riot ID up in known first (not case-sensitive), then in next.
// next may be nil, when HENRIKDEV_API_KEY isn't set.
func KnownAccounts(known []Player, next AccountLookup) AccountLookup {
	accounts := make(map[string]lookup.Account, len(known))
	for _, player := range known {
		accounts[strings.ToLower(player.RiotID())] = lookup.Account{PUUID: player.PUUID, Region: player.Region}
	}
	return &knownAccounts{known: accounts, next: next}
}

func (k *knownAccounts) Account(ctx context.Context, gameName, tagLine string) (lookup.Account, error) {
	if account, ok := k.known[strings.ToLower(gameName+"#"+tagLine)]; ok {
		return account, nil
	}
	if k.next == nil {
		return lookup.Account{}, errNoAPIKey
	}
	return k.next.Account(ctx, gameName, tagLine)
}

// Reloader reads the test players file again when it changes (the AWS test site replaces
// it when a new list is uploaded). A file that can't be read or loaded keeps the current
// players, and is logged once per version.
type Reloader struct {
	path     string
	list     *PlayerList
	accounts AccountLookup
	seen     string
}

// NewReloader remembers the file's current version: call it just before the first load,
// so that load's version isn't read twice. accounts may be nil (no HENRIKDEV_API_KEY).
func NewReloader(path string, list *PlayerList, accounts AccountLookup) *Reloader {
	r := &Reloader{path: path, list: list, accounts: accounts}
	r.seen, _ = r.version()
	return r
}

// Run checks the file every interval until ctx ends.
func (r *Reloader) Run(ctx context.Context, interval time.Duration) {
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			checkCtx, cancel := context.WithTimeout(ctx, time.Minute)
			r.Check(checkCtx)
			cancel()
		}
	}
}

// Check loads the file if it changed since the last check, and reports whether the
// players were replaced.
func (r *Reloader) Check(ctx context.Context) bool {
	version, err := r.version()
	if err != nil {
		if r.seen != "missing" {
			slog.Warn("test players: can't read the file; keeping the current players", "file", r.path, "err", err, "count", len(r.list.Players()))
			r.seen = "missing"
		}
		return false
	}
	if version == r.seen {
		return false
	}
	r.seen = version
	loaded, err := LoadPlayers(ctx, r.path, KnownAccounts(r.list.Players(), r.accounts))
	if err != nil {
		slog.Warn("test players: the new file can't be loaded; keeping the current players", "err", err, "count", len(r.list.Players()))
		return false
	}
	for _, left := range loaded.LeftOut {
		slog.Warn("test player left out: couldn't look up their puuid", "player", left.Position, "riot_id", left.RiotID, "reason", left.Reason)
	}
	r.list.Set(loaded.Players)
	slog.Info("test players reloaded", "file", r.path, "count", len(loaded.Players), "puuids_looked_up", loaded.LookedUp,
		"without_email", WithoutEmail(loaded.Players))
	return true
}

func (r *Reloader) version() (string, error) {
	info, err := os.Stat(r.path)
	if err != nil {
		return "", err
	}
	return fmt.Sprintf("%d/%d", info.ModTime().UnixNano(), info.Size()), nil
}
