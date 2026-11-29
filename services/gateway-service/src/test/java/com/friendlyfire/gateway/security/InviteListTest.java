package com.friendlyfire.gateway.security;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.friendlyfire.gateway.testsupport.MutableClock;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.FileTime;
import java.time.Duration;
import java.time.Instant;
import java.util.Optional;
import java.util.Set;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import tools.jackson.databind.json.JsonMapper;

class InviteListTest {

    private static final Duration RECHECK = Duration.ofSeconds(10);
    private static final JsonMapper JSON = JsonMapper.builder().build();

    @TempDir
    Path dir;

    private final MutableClock clock = new MutableClock(Instant.parse("2026-11-28T12:00:00Z"));

    @Test
    void withoutAFileOnlyTheFixedEmailsAreInvited() {
        InviteList invites = new InviteList(Set.of("sam@example.com"), Optional.empty(), JSON, clock, RECHECK);

        assertThat(invites.contains(" SAM@example.com ")).isTrue();
        assertThat(invites.contains("kim@example.com")).isFalse();
        assertThat(invites.contains(null)).isFalse();
    }

    @Test
    void theTestPlayersEmailsAreInvitedWhateverTheirCase() throws IOException {
        Path file = write("""
                [{"gameName": "Sam", "email": " Sam@Example.com "},
                 {"gameName": "Kim", "email": "kim@example.com"},
                 {"gameName": "Riley"}]""", 1);

        InviteList invites = new InviteList(Set.of("pm@example.com"), Optional.of(file), JSON, clock, RECHECK);

        assertThat(invites.contains("sam@example.com")).isTrue();
        assertThat(invites.contains("KIM@example.com")).isTrue();
        assertThat(invites.contains("pm@example.com")).isTrue();
        assertThat(invites.contains("riley@example.com")).isFalse();
    }

    @Test
    void aChangedFileIsPickedUpAtTheNextCheck() throws IOException {
        Path file = write("[{\"email\": \"sam@example.com\"}]", 1);
        InviteList invites = new InviteList(Set.of(), Optional.of(file), JSON, clock, RECHECK);

        write("[{\"email\": \"kim@example.com\"}]", 2);
        assertThat(invites.contains("kim@example.com")).as("not checked again yet").isFalse();

        clock.advance(RECHECK);
        assertThat(invites.contains("kim@example.com")).isTrue();
        assertThat(invites.contains("sam@example.com")).as("removed from the file").isFalse();
    }

    @Test
    void aBrokenFileKeepsTheLastGoodList() throws IOException {
        Path file = write("[{\"email\": \"sam@example.com\"}]", 1);
        InviteList invites = new InviteList(Set.of(), Optional.of(file), JSON, clock, RECHECK);

        write("[{\"email\": \"kim@exam", 2);
        clock.advance(RECHECK);
        assertThat(invites.contains("sam@example.com")).isTrue();

        write("{\"email\": \"kim@example.com\"}", 3);
        clock.advance(RECHECK);
        assertThat(invites.contains("sam@example.com")).as("not an array").isTrue();
        assertThat(invites.contains("kim@example.com")).isFalse();
    }

    @Test
    void aMissingFileKeepsTheLastGoodListAndIsReadWhenItComesBack() throws IOException {
        Path file = write("[{\"email\": \"sam@example.com\"}]", 1);
        InviteList invites = new InviteList(Set.of(), Optional.of(file), JSON, clock, RECHECK);

        Files.delete(file);
        clock.advance(RECHECK);
        assertThat(invites.contains("sam@example.com")).isTrue();

        write("[{\"email\": \"kim@example.com\"}]", 2);
        clock.advance(RECHECK);
        assertThat(invites.contains("kim@example.com")).isTrue();
    }

    @Test
    void aFileThatIsntThereAtStartupInvitesNobodyUntilItAppears() throws IOException {
        Path file = dir.resolve("testplayers.json");
        InviteList invites = new InviteList(Set.of(), Optional.of(file), JSON, clock, RECHECK);
        assertThat(invites.contains("sam@example.com")).isFalse();

        write("[{\"email\": \"sam@example.com\"}]", 1);
        clock.advance(RECHECK);
        assertThat(invites.contains("sam@example.com")).isTrue();
    }

    @Test
    void emailsRejectsAnythingButAnArray() {
        assertThatThrownBy(() -> InviteList.emails(JSON.readTree("{}"))).isInstanceOf(IllegalArgumentException.class);
    }

    /** Writes the file with a distinct modification time, as a real upload would have. */
    private Path write(String content, int version) throws IOException {
        Path file = dir.resolve("testplayers.json");
        Files.writeString(file, content);
        Files.setLastModifiedTime(file, FileTime.from(Instant.parse("2026-11-28T10:00:00Z").plusSeconds(version)));
        return file;
    }
}
