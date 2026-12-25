package eilikplayer;
/** The real robot's screen, 128 x 64 dots. The game draws it on the player's face. */
public final class Screen {
    public static volatile byte[] dots;
    public static volatile int version;
    private Screen() { }
    public static void show(byte[] b) { if (b.length == 1024 && !java.util.Arrays.equals(b, dots)) { dots = b; version++; } }
    /** The panel is mounted upside down, so this turns it round. */
    public static boolean lit(byte[] b, int x, int y) { x = 127 - x; y = 63 - y; return (b[(y >> 3) * 128 + x] >> (y & 7) & 1) != 0; }
}
