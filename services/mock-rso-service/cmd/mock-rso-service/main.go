// Command mock-rso-service stands in for Riot Sign-On until Riot approves the app.
package main

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/SaswatM-62/FriendlyFire/services/mock-rso-service/internal/config"
	"github.com/SaswatM-62/FriendlyFire/services/mock-rso-service/internal/lookup"
	"github.com/SaswatM-62/FriendlyFire/services/mock-rso-service/internal/rso"
)

const serviceName = "mock-rso-service"

// playersRecheck is how often the test players file is checked for changes.
const playersRecheck = 10 * time.Second

func main() {
	slog.SetDefault(slog.New(slog.NewTextHandler(os.Stdout, nil)).With("service", serviceName))
	if err := run(); err != nil {
		slog.Error("stopped", "err", err)
		os.Exit(1)
	}
}

func run() error {
	cfg, err := config.Load(os.Getenv)
	if err != nil {
		return err
	}
	var accounts rso.AccountLookup
	if cfg.HenrikDevAPIKey != "" {
		accounts = lookup.NewHenrikDev(cfg.HenrikDevBaseURL, cfg.HenrikDevAPIKey, &http.Client{Timeout: 10 * time.Second})
	}
	list := rso.NewPlayerList(nil)
	reloader := rso.NewReloader(cfg.PlayersFile, list, accounts)
	players, err := loadPlayers(cfg.PlayersFile, accounts)
	if err != nil {
		return err
	}
	list.Set(players)
	if missing := rso.WithoutEmail(players); missing > 0 {
		slog.Warn("some test players have no email, so nobody can link them", "count", missing)
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, os.Interrupt)
	defer stop()
	// A changed file (a new list uploaded on the AWS test site, or an edit locally) is
	// picked up without a restart.
	go reloader.Run(ctx, playersRecheck)

	server := &http.Server{
		Addr:              fmt.Sprintf(":%d", cfg.HTTPPort),
		Handler:           rso.NewHandler(list, cfg.RedirectURIs, time.Now),
		ReadHeaderTimeout: 5 * time.Second,
	}
	go func() {
		<-ctx.Done()
		slog.Info("shutting down")
		shutdownCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = server.Shutdown(shutdownCtx)
	}()

	slog.Info("listening", "port", cfg.HTTPPort)
	if err := server.ListenAndServe(); !errors.Is(err, http.ErrServerClosed) {
		return err
	}
	return nil
}

// loadPlayers reads the test players, looking up missing PUUIDs through accounts
// (nil when HENRIKDEV_API_KEY isn't set). A player whose lookup fails is left out and logged.
func loadPlayers(path string, accounts rso.AccountLookup) ([]rso.Player, error) {
	ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
	defer cancel()
	loaded, err := rso.LoadPlayers(ctx, path, accounts)
	if err != nil {
		return nil, err
	}
	for _, left := range loaded.LeftOut {
		slog.Warn("test player left out: couldn't look up their puuid", "player", left.Position, "riot_id", left.RiotID, "reason", left.Reason)
	}
	slog.Info("test players loaded", "file", path, "count", len(loaded.Players), "puuids_looked_up", loaded.LookedUp)
	return loaded.Players, nil
}
