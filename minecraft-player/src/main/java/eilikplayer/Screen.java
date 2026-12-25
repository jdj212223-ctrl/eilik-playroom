package eilikplayer;
/** The real robot's screen, 128 x 64 dots. The game draws it on the player's face. */
public final class Screen {
    public static volatile byte[] dots;
    public static volatile int version;
    /** While its player is scared, the face shows that instead of the robot's screen. */
    private static volatile boolean scared;
    private static final byte[] FEAR = fear();
    private Screen() { }
    public static boolean scared() { return scared; }
    public static void scared(boolean on) { if (on != scared) { scared = on; version++; } }
    public static byte[] shown() { return scared ? FEAR : dots; }

    /** Wide eyes with tiny pupils and a wobbly mouth, stored upside down like the real panel. */
    private static byte[] fear() {
        byte[] b = new byte[1024];
        for (int x = 0; x < 128; x++) for (int y = 0; y < 64; y++) {
            double l = Math.hypot(x - 36, y - 25), r = Math.hypot(x - 92, y - 25), e = Math.min(l, r);
            if (e < 17 && e > 13 || e < 5 || Math.abs(x - 64) < 17 && Math.abs(y - 53 - Math.sin(x * 0.7) * 3) < 2.2) { int X = 127 - x, Y = 63 - y; b[(Y >> 3) * 128 + X] |= (byte) (1 << (Y & 7)); }
        }
        return b;
    }
    public static void show(byte[] b) { if (b.length == 1024 && !java.util.Arrays.equals(b, dots)) { dots = b; version++; } }
    /** The panel is mounted upside down, so this turns it round. */
    public static boolean lit(byte[] b, int x, int y) { x = 127 - x; y = 63 - y; return (b[(y >> 3) * 128 + x] >> (y & 7) & 1) != 0; }
}
