package com.friendlyfire.gateway.security;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.BasicFileAttributes;
import java.time.Clock;
import java.time.Duration;
import java.util.HashSet;
import java.util.Locale;
import java.util.Optional;
import java.util.Set;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

/**
 * The emails production lets in (FF-618): INVITED_EMAILS, plus the emails in the mock RSO's
 * test player file when INVITED_EMAILS_FILE points at it (the AWS test site does). The file
 * is checked again at most every {@code recheck}, on the next sign-in check, and re-read
 * when it changed, so a new tester is in within seconds without a restart. A missing or
 * broken file keeps the last good list.
 */
public final class InviteList {

    private static final Logger log = LoggerFactory.getLogger(InviteList.class);

    private final Set<String> fixed;
    private final Optional<Path> file;
    private final JsonMapper json;
    private final Clock clock;
    private final long recheckMillis;

    private volatile Set<String> fromFile = Set.of();
    private volatile long nextCheckMillis = Long.MIN_VALUE;
    /** The version of the file last read (or found broken), so each version is read once. */
    private String seen = "";

    public InviteList(Set<String> fixed, Optional<Path> file, JsonMapper json, Clock clock, Duration recheck) {
        this.fixed = Set.copyOf(fixed);
        this.file = file;
        this.json = json;
        this.clock = clock;
        this.recheckMillis = recheck.toMillis();
        refreshIfDue();
    }

    /** Whether this email is invited, ignoring case and surrounding spaces. */
    public boolean contains(String email) {
        if (email == null) {
            return false;
        }
        String normalized = email.strip().toLowerCase(Locale.ROOT);
        if (fixed.contains(normalized)) {
            return true;
        }
        refreshIfDue();
        return fromFile.contains(normalized);
    }

    private void refreshIfDue() {
        if (file.isEmpty() || clock.millis() < nextCheckMillis) {
            return;
        }
        synchronized (this) {
            long now = clock.millis();
            if (now < nextCheckMillis) {
                return;
            }
            nextCheckMillis = now + recheckMillis;
            reload(file.get());
        }
    }

    private void reload(Path path) {
        String version;
        try {
            BasicFileAttributes attributes = Files.readAttributes(path, BasicFileAttributes.class);
            version = attributes.lastModifiedTime() + "/" + attributes.size();
        } catch (IOException e) {
            if (!seen.equals("missing")) {
                log.warn("Invite list: can't read {} ({}); keeping the last list of {} emails",
                        path, e.getMessage(), fromFile.size());
                seen = "missing";
            }
            return;
        }
        if (version.equals(seen)) {
            return;
        }
        seen = version;
        try {
            fromFile = emails(json.readTree(Files.readString(path)));
            log.info("Invite list: {} test player emails from {}", fromFile.size(), path);
        } catch (IOException | JacksonException | IllegalArgumentException e) {
            log.warn("Invite list: {} isn't a valid test player list ({}); keeping the last list of {} emails",
                    path, e.getMessage(), fromFile.size());
        }
    }

    /** The emails in a test player list: a JSON array of players, each with an optional email. */
    static Set<String> emails(JsonNode players) {
        if (!players.isArray()) {
            throw new IllegalArgumentException("expected a JSON array of players");
        }
        Set<String> emails = new HashSet<>();
        for (JsonNode player : players) {
            JsonNode email = player.get("email");
            if (email != null && email.isString() && !email.asString().isBlank()) {
                emails.add(email.asString().strip().toLowerCase(Locale.ROOT));
            }
        }
        return Set.copyOf(emails);
    }
}
