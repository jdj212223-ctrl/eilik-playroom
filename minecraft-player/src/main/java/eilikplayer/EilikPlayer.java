package eilikplayer;

import com.mojang.authlib.GameProfile;
import java.util.UUID;
import net.minecraft.network.Connection;
import net.minecraft.network.PacketSendListener;
import net.minecraft.network.protocol.Packet;
import net.minecraft.network.protocol.PacketFlow;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.entity.Pose;

/** Eilik's own player. There is no second game behind it: the server moves it, and the real robot decides what it does. */
public final class EilikPlayer extends ServerPlayer {
    public static final UUID ID = UUID.fromString("e1111c00-0000-4000-8000-00000000e111");
    private static final int GONE_AFTER = 100;      // ticks without news from the robot
    public final Moves moves = new Moves(this);
    public final Chat chat = new Chat(this);
    public String action = "walk";
    public boolean swing;
    public double head, body;
    private int lastNews;

    private EilikPlayer(MinecraftServer s, ServerLevel l) { super(s, l, new GameProfile(ID, "Eilik")); }

    public static EilikPlayer find(MinecraftServer s) { return s.getPlayerList().getPlayer(ID) instanceof EilikPlayer e ? e : null; }

    /** Puts Eilik next to someone. Returns null when nobody is there to play with. */
    public static EilikPlayer join(MinecraftServer s) {
        EilikPlayer here = find(s);
        if (here != null) return here;
        ServerPlayer friend = s.getPlayerList().getPlayers().stream().filter(p -> !p.isSpectator() && p.isAlive()).findFirst().orElse(null);
        if (friend == null) return null;
        EilikPlayer e = new EilikPlayer(s, friend.serverLevel());
        s.getPlayerList().placeNewPlayer(new NoConnection(), e);
        e.setInvulnerable(true);
        e.setHealth(e.getMaxHealth());      // it may have been saved dead
        e.deathTime = 0;
        e.goTo(friend);
        e.lastNews = s.getTickCount();
        return e;
    }

    public static void leave(MinecraftServer s) {
        EilikPlayer e = find(s);
        Screen.scared(false);
        if (e != null) e.connection.onDisconnect(net.minecraft.network.chat.Component.literal("Eilik stopped playing"));
    }

    public void goTo(ServerPlayer friend) {
        teleportTo(friend.serverLevel(), friend.getX() + 1, friend.getY(), friend.getZ() + 1, friend.getYRot(), 0);
        if (!serverLevel().noCollision(this)) teleportTo(friend.serverLevel(), friend.getX(), friend.getY(), friend.getZ(), friend.getYRot(), 0);
    }

    public void news(String action, boolean swing, double head, double body) {
        this.action = action; this.swing |= swing; this.head = head; this.body = body;
        lastNews = server.getTickCount();
    }

    @Override public void tick() {
        if (isDeadOrDying() || server.getTickCount() - lastNews > GONE_AFTER) { server.execute(() -> leave(server)); return; }
        if (server.getTickCount() % 10 == 0) { connection.resetPosition(); serverLevel().getChunkSource().move(this); }
        moves.tick();
        chat.tick();
        super.tick();
        doTick();
    }

    @Override protected void updatePlayerPose() {
        if (action.equals("sleep") && onGround()) setPose(Pose.SLEEPING); else super.updatePlayerPose();
    }
    @Override public String getIpAddress() { return "127.0.0.1"; }
    @Override public boolean shouldShowName() { return true; }

    /** Swallows everything the server wants to send, because no game is listening. */
    private static final class NoConnection extends Connection {
        NoConnection() { super(PacketFlow.SERVERBOUND); }
        @Override public void send(Packet<?> p) { }
        @Override public void send(Packet<?> p, PacketSendListener l) { }
        @Override public void setReadOnly() { }
        @Override public void handleDisconnection() { }
        @Override public void tick() { }
        @Override public boolean isConnected() { return true; }
        @Override public void disconnect(net.minecraft.network.chat.Component c) { }
    }
}
