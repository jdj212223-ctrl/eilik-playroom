package eilikplayer;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Base64;
import net.fabricmc.api.ClientModInitializer;
import net.fabricmc.fabric.api.client.event.lifecycle.v1.ClientTickEvents;
import net.minecraft.client.Screenshot;
import net.minecraft.core.BlockPos;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.level.block.Blocks;

/** Opens a small world, stands in front of Eilik, takes a picture with the game's own screenshot function, and quits. */
public final class EilikPhoto implements ClientModInitializer {
    private int t;
    @Override public void onInitializeClient() {
        if (!Boolean.getBoolean("eilik.photo")) return;
        byte[] face = new byte[1024];           // happy eyes and a smile, stored upside down like the real panel
        for (int x = 0; x < 128; x++) for (int y = 0; y < 64; y++) {
            boolean eye = Math.hypot(x - 36, y - 24) < 13 || Math.hypot(x - 92, y - 24) < 13, smile = y > 44 && Math.abs(Math.hypot(x - 64, y - 38) - 15) < 2.5;
            if (eye || smile) { int X = 127 - x, Y = 63 - y; face[(Y >> 3) * 128 + X] |= (byte) (1 << (Y & 7)); }
        }
        String screen = Base64.getEncoder().encodeToString(face);
        ClientTickEvents.END_CLIENT_TICK.register(mc -> {
            var server = mc.getSingleplayerServer();
            if (mc.player == null || server == null) return;
            t++;
            if (t == 1) { try { Files.writeString(Path.of(System.getProperty("eilik.key")), "0123456789abcdef0123456789abcdef"); } catch (java.io.IOException e) { throw new RuntimeException(e); } }
            if (t == 40) server.execute(() -> {
                ServerPlayer p = server.getPlayerList().getPlayer(mc.player.getUUID()); var l = p.serverLevel(); l.setDayTime(6000);
                BlockPos o = new BlockPos(p.getBlockX(), 150, p.getBlockZ());
                for (int x = -8; x <= 8; x++) for (int z = -4; z <= 12; z++) l.setBlock(o.offset(x, -1, z), Blocks.SMOOTH_STONE.defaultBlockState(), 3);
                int i = 0; for (ActionBlock b : EilikMod.BLOCKS.values()) l.setBlock(o.offset(6 - i % 7 * 2, i / 7 * 2, 7), b.defaultBlockState().setValue(ActionBlock.POWERED, i++ % 5 == 4), 2);
                p.teleportTo(l, o.getX() + 0.5, 150, o.getZ() + 0.5, 0, 5);
            });
            if (t > 60 && t % 5 == 0) EilikTest.mcp("0123456789abcdef0123456789abcdef", "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"eilik_update\",\"arguments\":{\"action\":\"love\",\"head\":0,\"body\":0,\"screen\":\"" + screen + "\"}}}");
            if (t == 90) server.execute(() -> { EilikPlayer e = EilikPlayer.find(server); ServerPlayer p = server.getPlayerList().getPlayer(mc.player.getUUID()); if (e != null) e.teleportTo(p.serverLevel(), p.getX(), 150, p.getZ() + 2.6, 180, 0); });
            if (t == 150) Screenshot.grab(mc.gameDirectory, "eilik.png", mc.getMainRenderTarget(), c -> { });
            if (t == 170) mc.stop();
        });
    }
}
