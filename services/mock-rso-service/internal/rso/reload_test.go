package rso_test

import (
	"context"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/SaswatM-62/FriendlyFire/services/mock-rso-service/internal/lookup"
	"github.com/SaswatM-62/FriendlyFire/services/mock-rso-service/internal/rso"
	"github.com/SaswatM-62/FriendlyFire/services/mock-rso-service/internal/testutil"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

const (
	samFile    = `[{"puuid": "p-sam", "gameName": "Sam", "tagLine": "NA1", "region": "na", "email": "sam@example.test"}]`
	samKimFile = `[{"puuid": "p-sam", "gameName": "Sam", "tagLine": "NA1", "region": "na", "email": "sam@example.test"},
	               {"puuid": "p-kim", "gameName": "Kim", "tagLine": "KR1", "region": "ap", "email": "kim@example.test"}]`
)

// rewrite replaces the file with a distinct modification time, as an upload would.
func rewrite(t *testing.T, path, content string, version int) {
	t.Helper()
	require.NoError(t, os.WriteFile(path, []byte(content), 0o600))
	stamp := time.Date(2026, 11, 28, 10, 0, version, 0, time.UTC)
	require.NoError(t, os.Chtimes(path, stamp, stamp))
}

// startReloader loads the file like main does: reloader first, then the first load.
func startReloader(t *testing.T, content string, accounts rso.AccountLookup) (string, *rso.PlayerList, *rso.Reloader) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "testplayers.json")
	rewrite(t, path, content, 1)
	list := rso.NewPlayerList(nil)
	reloader := rso.NewReloader(path, list, accounts)
	loaded, err := rso.LoadPlayers(context.Background(), path, accounts)
	require.NoError(t, err)
	list.Set(loaded.Players)
	return path, list, reloader
}

func riotIDs(players []rso.Player) []string {
	ids := make([]string, 0, len(players))
	for _, player := range players {
		ids = append(ids, player.RiotID())
	}
	return ids
}

func TestAnUnchangedFileIsNotLoadedAgain(t *testing.T) {
	_, list, reloader := startReloader(t, samFile, nil)

	assert.False(t, reloader.Check(context.Background()))
	assert.Equal(t, []string{"Sam#NA1"}, riotIDs(list.Players()))
}

func TestAChangedFileReplacesThePlayers(t *testing.T) {
	path, list, reloader := startReloader(t, samFile, nil)

	rewrite(t, path, samKimFile, 2)

	assert.True(t, reloader.Check(context.Background()))
	assert.Equal(t, []string{"Sam#NA1", "Kim#KR1"}, riotIDs(list.Players()))
	assert.False(t, reloader.Check(context.Background()), "the same version is read once")
}

func TestABrokenFileKeepsTheCurrentPlayers(t *testing.T) {
	path, list, reloader := startReloader(t, samFile, nil)

	rewrite(t, path, `[{"gameName": "Kim"`, 2)
	assert.False(t, reloader.Check(context.Background()))
	rewrite(t, path, `[]`, 3)
	assert.False(t, reloader.Check(context.Background()), "an empty list is refused too")

	assert.Equal(t, []string{"Sam#NA1"}, riotIDs(list.Players()))
}

func TestAMissingFileKeepsTheCurrentPlayersUntilItComesBack(t *testing.T) {
	path, list, reloader := startReloader(t, samFile, nil)

	require.NoError(t, os.Remove(path))
	assert.False(t, reloader.Check(context.Background()))
	assert.Equal(t, []string{"Sam#NA1"}, riotIDs(list.Players()))

	rewrite(t, path, samKimFile, 2)
	assert.True(t, reloader.Check(context.Background()))
	assert.Len(t, list.Players(), 2)
}

func TestAReloadOnlyLooksUpRiotIDsThatAreNewToTheList(t *testing.T) {
	accounts := &testutil.FakeAccounts{Accounts: map[string]lookup.Account{
		"Sam#NA1": {PUUID: "p-sam", Region: "na"},
		"Kim#KR1": {PUUID: "p-kim", Region: "ap"},
	}}
	path, list, reloader := startReloader(t, `[{"gameName": "Sam", "tagLine": "NA1", "email": "sam@example.test"}]`, accounts)
	require.Equal(t, []string{"Sam#NA1"}, accounts.Calls)

	rewrite(t, path, `[{"gameName": "sam", "tagLine": "na1", "email": "sam@example.test"},
	                   {"gameName": "Kim", "tagLine": "KR1", "email": "kim@example.test"}]`, 2)

	require.True(t, reloader.Check(context.Background()))
	assert.Equal(t, []string{"Sam#NA1", "Kim#KR1"}, accounts.Calls, "Sam's PUUID came from the current list")
	players := list.Players()
	require.Len(t, players, 2)
	assert.Equal(t, "p-sam", players[0].PUUID)
	assert.Equal(t, "p-kim", players[1].PUUID)
	assert.Equal(t, "ap", players[1].Region)
}

func TestWithoutAnAPIKeyANewPlayerWithoutAPUUIDIsLeftOutOnReload(t *testing.T) {
	path, list, reloader := startReloader(t, samFile, nil)

	rewrite(t, path, `[{"puuid": "p-sam", "gameName": "Sam", "tagLine": "NA1", "region": "na", "email": "sam@example.test"},
	                   {"gameName": "Kim", "tagLine": "KR1", "email": "kim@example.test"}]`, 2)

	require.True(t, reloader.Check(context.Background()))
	assert.Equal(t, []string{"Sam#NA1"}, riotIDs(list.Players()))
}

func TestRunStopsWithItsContext(t *testing.T) {
	_, _, reloader := startReloader(t, samFile, nil)
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() {
		reloader.Run(ctx, time.Millisecond)
		close(done)
	}()

	cancel()

	select {
	case <-done:
	case <-time.After(3 * time.Second):
		t.Fatal("Run didn't stop within 3 seconds")
	}
}
