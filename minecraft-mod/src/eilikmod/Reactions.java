package eilikmod;

/** Turns changes in the game into something for Eilik to do. The most urgent thing wins. */
public final class Reactions {
    private Snapshot last = new Snapshot();
    private String showing = "";
    private long until;
    private int rank;
    private long lastAt;
    private double drop;
    // What Eilik remembers between looks, to feel more than the moment. Times are in milliseconds, 0 = not now.
    private double ax, ay, az;                 // where the player last settled
    private long stillSince, calmSince, hurtAt, waterSince, monsterSince, monsterAt, deepAt, highAt;
    private boolean lowSeen, danger;
    private int yawns;

    private void forget(Snapshot s, long now) {
        ax = s.x; ay = s.y; az = s.z; stillSince = calmSince = hurtAt = now; waterSince = monsterSince = monsterAt = 0; lowSeen = danger = false; yawns = 0;
    }

    private void remember(Snapshot was, Snapshot s, long now) {
        double dx = s.x - ax, dy = s.y - ay, dz = s.z - az;
        if (dx * dx + dy * dy + dz * dz > 1) { ax = s.x; ay = s.y; az = s.z; stillSince = now; yawns = 0; }
        if (!s.underwater) waterSince = 0; else if (waterSince == 0) waterSince = now;
        if (s.monsterNear) { if (monsterSince == 0) monsterSince = now; monsterAt = now; }
        boolean hit = s.health < was.health - 0.4f;
        if (hit) hurtAt = now;
        if (hit || s.burning || s.monsterNear || drop > 0) calmSince = now;
        if (s.health <= s.maxHealth * 0.3f) lowSeen = true;
        if (s.health <= 4) danger = true;
    }

    /** How far the player has been falling fast, in blocks. Worked out from the height, so it needs nothing else from the game. */
    private void feelFall(Snapshot was, Snapshot s, long now) {
        double down = was.y - s.y, seconds = (now - lastAt) / 1000.0;
        lastAt = now;
        boolean fast = was.inWorld && s.inWorld && !s.dead && seconds > 0 && seconds < 1 && down < 30 && down / seconds > 8;      // faster than walking down stairs or flying down
        drop = fast ? drop + down : 0;
    }

    /** Returns a request for Eilik Playroom, or null when nothing new happened. */
    public String next(Snapshot s, long now) {
        Snapshot was = last;
        last = s;
        feelFall(was, s, now);
        if (!s.inWorld || s.dead || !was.inWorld || was.dead) forget(s, now); else remember(was, s, now);
        if (!s.inWorld) { boolean left = was.inWorld; showing = ""; until = 0; return left ? act("bye", 1, now, 4, "\"eyes\":\"happy\",\"mouth\":\"smile\",\"move\":\"wave\"") : null; }
        if (!was.inWorld) return act("hello", 1, now, 4, "\"words\":\"LET'S PLAY!\",\"move\":\"cheer\",\"sound\":\"hello\"");
        if (s.dead) return was.dead ? null : act("dead", 9, now, 8, "\"words\":\"GAME OVER\",\"move\":\"shy\",\"sound\":\"sad\"");
        if (was.dead) return act("back", 9, now, 3, "\"eyes\":\"dizzy\",\"mouth\":\"o\",\"move\":\"look\"");
        if (drop > 2.5) return steady("fall", 8, now, 2, "\"eyes\":\"scared\",\"mouth\":\"open\",\"move\":\"panic\",\"speed\":1.8" + (showing.equals("fall") ? "" : ",\"sound\":\"scream\""));
        if (s.creeperHissing) return steady("creeper", 8, now, 2, "\"words\":\"CREEPER!\",\"move\":\"cheer\",\"speed\":1.8" + (was.creeperHissing ? "" : ",\"sound\":\"boing\""));
        if (s.health < was.health - 0.4f) {
            boolean big = was.health - s.health >= 6;
            return act("hurt", 7, now, 2, big ? "\"eyes\":\"dizzy\",\"mouth\":\"open\",\"move\":\"no\",\"speed\":1.8,\"sound\":\"grumpy\"" : "\"eyes\":\"angry\",\"mouth\":\"frown\",\"move\":\"wiggle\",\"speed\":1.6,\"sound\":\"boing\"");
        }
        if (s.burning) return steady("fire", 6, now, 2, "\"words\":\"HOT!\",\"move\":\"wiggle\",\"speed\":1.8");
        if (waterSince != 0 && now - waterSince > 10000) return steady("air", 5, now, 2, "\"eyes\":\"scared\",\"mouth\":\"o\",\"move\":\"panic\",\"speed\":1.2");
        if (s.level > was.level && s.level / 10 > was.level / 10) return act("party", 5, now, 6, "\"words\":\"LEVEL " + s.level + "!\",\"move\":\"dance\",\"speed\":1.3,\"sound\":\"tada\"");
        if (s.level > was.level) return act("level", 5, now, 4, "\"eyes\":\"star\",\"mouth\":\"open\",\"move\":\"cheer\",\"sound\":\"tada\"");
        if (danger && now - calmSince >= 5000) { danger = false; return act("phew", 5, now, 3, "\"words\":\"PHEW!\",\"move\":\"breathe\",\"speed\":0.7"); }
        if (s.health <= s.maxHealth * 0.3f) return steady("low", 4, now, 3, "\"eyes\":\"sad\",\"mouth\":\"frown\",\"extra\":\"tear\",\"move\":\"shy\"");
        if (lowSeen && s.health >= s.maxHealth * 0.7f) { lowSeen = false; return act("better", 4, now, 4, "\"eyes\":\"happy\",\"mouth\":\"smile\",\"extra\":\"blush\",\"move\":\"cheer\",\"sound\":\"giggle\""); }
        if (s.monsters >= 4) return steady("horde", 3, now, 3, "\"eyes\":\"scared\",\"mouth\":\"open\",\"move\":\"panic\",\"speed\":1.6" + (showing.equals("horde") ? "" : ",\"sound\":\"scream\""));
        if (s.sleeping) return steady("sleep", 3, now, 4, "\"eyes\":\"sleepy\",\"extra\":\"zzz\",\"move\":\"breathe\",\"speed\":0.6");
        if (s.underwater) return steady("water", 3, now, 3, "\"eyes\":\"big\",\"mouth\":\"o\",\"move\":\"breathe\"");
        if (s.monsterNear) return steady("monster", 2, now, 3, "\"eyes\":\"scared\",\"mouth\":\"wobble\",\"move\":\"panic\",\"speed\":0.9" + (was.monsterNear ? "" : ",\"sound\":\"scream\""));
        // Short feelings about something that just changed. They outrank the slow ones below, so those wait their turn.
        if (monsterAt != 0 && now - monsterAt >= 2000) {
            boolean stayed = monsterAt - monsterSince >= 3000; monsterSince = monsterAt = 0;
            if (stayed) return act("relief", 3, now, 3, "\"eyes\":\"happy\",\"mouth\":\"o\",\"move\":\"breathe\",\"speed\":0.7");
        }
        if (s.food > was.food) return act("yum", 3, now, 3, "\"words\":\"YUM!\",\"move\":\"wiggle\",\"sound\":\"giggle\"");
        boolean gently = Math.abs(s.y - was.y) < 5;      // not a teleport
        if (gently && was.y >= 0 && s.y < 0 && (deepAt == 0 || now - deepAt > 300000)) { deepAt = now; return act("deep", 3, now, 4, "\"eyes\":\"scared\",\"mouth\":\"wobble\",\"move\":\"look\",\"speed\":0.7"); }
        if (gently && was.y < 200 && s.y >= 200 && (highAt == 0 || now - highAt > 300000)) { highAt = now; return act("high", 3, now, 4, "\"eyes\":\"star\",\"mouth\":\"o\",\"move\":\"look\""); }
        if (s.food <= 0) return steady("starving", 2, now, 4, "\"eyes\":\"dizzy\",\"mouth\":\"wobble\",\"move\":\"shy\"");
        if (s.food <= 6) return steady("hungry", 1, now, 4, "\"words\":\"HUNGRY\",\"move\":\"shy\"");
        // Nothing is going on.
        boolean still = now - stillSince >= 60000;
        if (!still && now - hurtAt >= 600000) { hurtAt = now; return act("proud", 1, now, 4, "\"eyes\":\"wink\",\"mouth\":\"smile\",\"move\":\"cheer\",\"sound\":\"giggle\""); }
        if (still && yawns >= 3) return steady("nap", 1, now, 4, "\"eyes\":\"sleepy\",\"extra\":\"zzz\",\"move\":\"breathe\",\"speed\":0.6");
        if (still && now - stillSince >= 60000 + yawns * 30000L) { yawns++; return act("bored", 1, now, 5, "\"eyes\":\"sleepy\",\"mouth\":\"o\",\"move\":\"look\",\"speed\":0.5"); }
        return null;
    }

    /** One-off events: skipped only while something more urgent is showing. */
    private String act(String name, int rank, long now, int seconds, String what) {
        if (now < until && this.rank > rank) return null;
        showing = name; this.rank = rank; until = now + seconds * 1000L;
        return "{\"from\":\"Minecraft\",\"seconds\":" + seconds + "," + what + "}";
    }

    /** Things that go on for a while: renewed just before they run out. */
    private String steady(String name, int rank, long now, int seconds, String what) {
        if (showing.equals(name) && now < until - 600) return null;
        return act(name, rank, now, seconds, what);
    }
}
