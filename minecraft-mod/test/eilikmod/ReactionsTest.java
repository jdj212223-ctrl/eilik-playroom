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
        x = s(9); x.monsterNear = true; check("then shows", r.next(x, 16000), "look");
        x = s(9); x.level = 4; check("level up", r.next(x, 20000), "tada");
        x = s(0); x.dead = true; x.level = 4; check("death", r.next(x, 21000), "GAME OVER");
        x = s(0); x.dead = true; x.level = 4; check("death shows once", r.next(x, 21100), null);
        x = s(20); x.level = 0; check("respawn", r.next(x, 22000), "dizzy");
        x = s(20); x.level = 0; x.sleeping = true; check("sleep", r.next(x, 30000), "zzz");
        x = s(20); x.level = 0; x.burning = true; check("fire", r.next(x, 31000), "HOT");
        check("leaving", r.next(new Snapshot(), 40000), "wave");
        System.exit(bad == 0 ? 0 : 1);
    }
}
