package eilikplayer;

import com.mojang.blaze3d.platform.NativeImage;
import net.fabricmc.api.ClientModInitializer;
import net.fabricmc.fabric.api.client.event.lifecycle.v1.ClientTickEvents;
import net.minecraft.client.renderer.texture.DynamicTexture;
import net.minecraft.resources.ResourceLocation;

/** Draws the player's skin, eight times finer than usual so the real screen fits on the face. */
public final class EilikClient implements ClientModInitializer {
    public static final ResourceLocation SKIN = EilikMod.id("live_skin");
    private static final int K = 8, WHITE = 0xFFFCFAF7, SHADE = 0xFFECE5DB, BLUE = 0xFFDC9F4D, DARK = 0xFF26170F, GLOW = 0xFFFFE673;   // colours are ABGR
    private DynamicTexture texture;
    private int drawn = -1;

    @Override public void onInitializeClient() {
        ClientTickEvents.END_CLIENT_TICK.register(mc -> {
            if (texture == null) { texture = new DynamicTexture(64 * K, 64 * K, true); mc.getTextureManager().register(SKIN, texture); }
            if (drawn == Screen.version) return;
            drawn = Screen.version;
            draw(texture.getPixels(), Screen.shown());
            texture.upload();
        });
    }

    private static void box(NativeImage i, int x, int y, int w, int h, int c) { i.fillRect(x * K, y * K, w * K, h * K, c); }

    private static void draw(NativeImage i, byte[] face) {
        i.fillRect(0, 0, 64 * K, 64 * K, 0);
        box(i, 0, 0, 32, 16, WHITE); box(i, 1, 10, 6, 4, BLUE); box(i, 17, 10, 6, 4, BLUE);              // head, with its blue ears
        i.fillRect(8 * K + 2, 9 * K + 4, 8 * K - 4, 5 * K, DARK);
        box(i, 16, 16, 24, 16, WHITE); box(i, 22, 22, 4, 4, SHADE); box(i, 23, 23, 2, 2, BLUE);           // body
        box(i, 40, 16, 16, 16, WHITE); box(i, 40, 16, 16, 5, BLUE); box(i, 32, 48, 16, 16, WHITE); box(i, 32, 48, 16, 5, BLUE);   // arms
        box(i, 0, 16, 16, 16, WHITE); box(i, 0, 27, 16, 5, BLUE); box(i, 16, 48, 16, 16, WHITE); box(i, 16, 59, 16, 5, BLUE);     // legs
        for (int y = 0; y < 32; y++) for (int x = 0; x < 64; x++) {
            boolean on;
            if (face == null) on = y > 8 && y < 24 && (x > 14 && x < 24 || x > 39 && x < 49);              // plain eyes until the robot is heard from
            else { int n = 0; for (int k = 0; k < 4; k++) if (Screen.lit(face, x * 2 + (k & 1), y * 2 + (k >> 1))) n++; on = n >= 2; }
            if (on) i.setPixelRGBA(8 * K + x, 9 * K + 8 + y, GLOW);
        }
    }
}
