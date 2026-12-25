package eilikmod;

/** Turns changes in the game into something for Eilik to do. The most urgent thing wins. */
public final class Reactions {
    private Snapshot last = new Snapshot();
    private String showing = "";
    private long until;
    private int rank;
    private long lastAt;
    private double drop;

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
        if (s.level > was.level) return act("level", 5, now, 4, "\"eyes\":\"star\",\"mouth\":\"open\",\"move\":\"cheer\",\"sound\":\"tada\"");
        if (s.health <= s.maxHealth * 0.3f) return steady("low", 4, now, 3, "\"eyes\":\"sad\",\"mouth\":\"frown\",\"extra\":\"tear\",\"move\":\"shy\"");
        if (s.sleeping) return steady("sleep", 3, now, 4, "\"eyes\":\"sleepy\",\"extra\":\"zzz\",\"move\":\"breathe\",\"speed\":0.6");
        if (s.underwater) return steady("water", 3, now, 3, "\"eyes\":\"big\",\"mouth\":\"o\",\"move\":\"breathe\"");
        if (s.monsterNear) return steady("monster", 2, now, 3, "\"eyes\":\"scared\",\"mouth\":\"wobble\",\"move\":\"panic\",\"speed\":0.9" + (was.monsterNear ? "" : ",\"sound\":\"scream\""));
        if (s.food <= 6) return steady("hungry", 1, now, 4, "\"words\":\"HUNGRY\",\"move\":\"shy\"");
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
