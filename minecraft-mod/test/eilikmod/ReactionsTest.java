package eilikmod;
public final class ReactionsTest {
    static int bad = 0;
    static void check(String what, String got, String want) { boolean ok = want == null ? got == null : got != null && got.contains(want); System.out.println((ok ? "PASS " : "FAIL ") + what + (ok ? "" : ": " + got)); if (!ok) bad++; }
    static Snapshot s(float health) { Snapshot s = new Snapshot(); s.inWorld = true; s.health = health; s.maxHealth = 20; s.food = 20; s.level = 3; return s; }
    public static void main(String[] a) {
        Reactions r = new Reactions(); Snapshot x;
        check("menu is quiet", r.next(new Snapshot(), 0), null);
        check("joining", r.next(s(20), 100), "LET'S PLAY");
        check("nothing new", r.next(s(20), 5000), null);
        check("small hit", r.next(s(17), 6000), "angry");
        check("big hit", r.next(s(9), 9000), "dizzy");
        x = s(9); x.creeperHissing = true; check("creeper", r.next(x, 12000), "CREEPER");
        x = s(9); x.creeperHissing = true; check("creeper isn't repeated at once", r.next(x, 12100), null);
        x = s(9); x.creeperHissing = true; check("creeper is renewed", r.next(x, 13500), "CREEPER");
        x = s(9); x.monsterNear = true; check("less urgent waits", r.next(x, 13700), null);
        x = s(9); x.monsterNear = true; check("scared of monsters", r.next(x, 16000), "scared");
        x = s(9); x.level = 4; check("level up", r.next(x, 20000), "tada");
        x = s(0); x.dead = true; x.level = 4; check("death", r.next(x, 21000), "GAME OVER");
        x = s(0); x.dead = true; x.level = 4; check("death shows once", r.next(x, 21100), null);
        x = s(20); x.level = 0; check("respawn", r.next(x, 22000), "dizzy");
        x = s(20); x.level = 0; x.sleeping = true; check("sleep", r.next(x, 30000), "zzz");
        x = s(20); x.level = 0; x.burning = true; check("fire", r.next(x, 31000), "HOT");
        x = s(20); x.level = 0; x.y = 100; r.next(x, 36000);
        String got = null; double y = 100, v = 0; long t = 36000; int first = 0;
        for (int i = 1; i <= 14; i++) { v += 2; y -= v * 0.1; t += 100; x = s(20); x.level = 0; x.y = y; String a1 = r.next(x, t); if (a1 != null && got == null) { got = a1; first = i; } }
        check("panics when falling, after " + first + " looks", got, "panic");
        r = new Reactions(); x = s(20); x.y = 80; r.next(x, 50000); r.next(x, 56000); got = null; y = 80;
        for (int i = 1; i <= 30; i++) { y -= 0.35; x = s(20); x.y = y; String a2 = r.next(x, 56000 + i * 100); if (a2 != null) got = a2; }
        check("walking down stairs is fine", got, null);
        x = s(20); x.y = -50; check("teleporting is fine", r.next(x, 59100), null);
        check("leaving", r.next(new Snapshot(), 40000), "wave");
        feelings();
        System.exit(bad == 0 ? 0 : 1);
    }

    /** A fresh player who joined at time 0 and has looked around once, standing at height 70. */
    static Reactions joined() { Reactions r = new Reactions(); r.next(at(20, 0), 0); return r; }
    static Snapshot at(float health, double x) { Snapshot s = s(health); s.y = 70; s.x = x; return s; }
    /** Walks along for a while with nothing else going on, and returns anything Eilik did. */
    static String walk(Reactions r, float health, long from, long to) { String got = null; for (long t = from; t <= to; t += 500) { String a = r.next(at(health, t / 100.0), t); if (a != null && got == null) got = a; } return got; }

    static void feelings() {
        Reactions r = joined(); Snapshot x;
        x = at(20, 1); x.food = 12; r.next(x, 1000);
        x = at(20, 2); x.food = 16; check("eating", r.next(x, 2000), "YUM");
        x = at(20, 3); x.food = 16; check("eating shows once", r.next(x, 2500), null);
        x = at(20, 4); x.food = 0; check("starving", r.next(x, 9000), "dizzy");

        r = joined();
        check("close call hurts first", r.next(at(3, 1), 1000), "dizzy");
        check("still shaken", walk(r, 3, 1500, 5500), "tear");
        check("phew after a close call", walk(r, 3, 6000, 7000), "PHEW");
        check("glad to be healed", r.next(at(16, 90), 12000), "cheer");
        check("healed shows once", r.next(at(16, 91), 12500), null);

        r = joined();
        x = at(20, 1); x.monsterNear = true; check("monster", r.next(x, 1000), "scared");
        x = at(20, 2); x.monsterNear = true; r.next(x, 5000);
        check("monster only just left", r.next(at(20, 3), 6000), null);
        check("relief when the monster is gone", r.next(at(20, 4), 7500), "happy");
        x = at(20, 5); x.monsterNear = true; x.monsters = 5; check("many monsters", r.next(x, 12000), "open");

        r = joined(); String got = null;
        for (long t = 1000; t <= 9000; t += 1000) { x = at(20, t / 100.0); x.underwater = true; got = r.next(x, t); }
        check("a short dive is fine", got, null);
        for (long t = 10000; t <= 12000; t += 1000) { x = at(20, t / 100.0); x.underwater = true; String a = r.next(x, t); if (a != null) got = a; }
        check("worried when underwater for long", got, "panic");

        r = joined();
        x = at(20, 1); x.y = 1; r.next(x, 1000);
        x = at(20, 2); x.y = -1; check("spooked deep underground", r.next(x, 1500), "wobble");
        x = at(20, 3); x.y = 1; r.next(x, 8000);
        x = at(20, 4); x.y = -1; check("but not every time", r.next(x, 8500), null);
        x = at(20, 5); x.y = 199; r.next(x, 20000);
        x = at(20, 6); x.y = 201; check("amazed high up", r.next(x, 20500), "star");

        r = joined();
        x = at(20, 1); x.level = 9; r.next(x, 1000);
        x = at(20, 2); x.level = 10; check("party at level 10", r.next(x, 2000), "LEVEL 10");

        r = joined();
        check("nothing for nine minutes", walk(r, 20, 500, 9 * 60000), null);
        check("proud after ten minutes unhurt", walk(r, 20, 9 * 60000, 10 * 60000 + 1000), "wink");

        r = joined();
        check("standing still for a bit is fine", r.next(at(20, 0), 50000), null);
        check("bored when nothing happens", r.next(at(20, 0), 61000), "sleepy");
        check("yawns only now and then", r.next(at(20, 0), 70000), null);
        r.next(at(20, 0), 92000); r.next(at(20, 0), 123000);
        check("falls asleep in the end", r.next(at(20, 0), 154000), "zzz");
        check("wakes up when you move", r.next(at(20, 5), 155000), null);
    }
}
