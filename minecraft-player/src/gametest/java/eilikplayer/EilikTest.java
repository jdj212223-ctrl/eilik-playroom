package eilikplayer;

import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.concurrent.CompletableFuture;
import net.fabricmc.fabric.api.gametest.v1.FabricGameTest;
import net.minecraft.core.BlockPos;
import net.minecraft.gametest.framework.GameTest;
import net.minecraft.gametest.framework.GameTestHelper;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.phys.BlockHitResult;
import net.minecraft.world.phys.Vec3;

public class EilikTest implements FabricGameTest {
    private static final String KEY = "0123456789abcdef0123456789abcdef";
    private static final HttpClient HTTP = HttpClient.newHttpClient();

    static CompletableFuture<HttpResponse<String>> mcp(String key, String body, String... more) {
        HttpRequest.Builder b = HttpRequest.newBuilder(URI.create("http://127.0.0.1:" + McpServer.PORT + "/mcp")).header("Authorization", "Bearer " + key).POST(HttpRequest.BodyPublishers.ofString(body));
        if (more.length > 0) b.headers(more);
        return HTTP.sendAsync(b.build(), HttpResponse.BodyHandlers.ofString());
    }
    static CompletableFuture<HttpResponse<String>> update(String action) {
        return mcp(KEY, "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"eilik_update\",\"arguments\":{\"action\":\"" + action + "\",\"swing\":true,\"head\":0.5,\"body\":9}}}");
    }

    @GameTest(template = EMPTY_STRUCTURE, timeoutTicks = 600)
    public void eilikPlays(GameTestHelper h) throws Exception {
        Files.writeString(Path.of(System.getProperty("eilik.key")), KEY);
        for (int x = 0; x < 8; x++) for (int z = 0; z < 8; z++) h.setBlock(x, 1, z, Blocks.STONE);
        BlockPos dance = new BlockPos(6, 2, 6), sleep = new BlockPos(1, 2, 6);
        h.setBlock(dance, EilikMod.BLOCKS.get("dance")); h.setBlock(sleep, EilikMod.BLOCKS.get("sleep"));
        var server = h.getLevel().getServer();
        String[] problem = { null };
        java.util.function.BiConsumer<Boolean, String> check = (ok, what) -> { EilikMod.LOG.info("{} {}", ok ? "PASS" : "FAIL", what); if (!ok && problem[0] == null) problem[0] = what; };

        // A pretend Ollama: a messy answer, the same one again, a new one, and then it is broken.
        var asked = new java.util.concurrent.CopyOnWriteArrayList<String>(); var said = new java.util.concurrent.CopyOnWriteArrayList<String>();
        var ollama = com.sun.net.httpserver.HttpServer.create(new java.net.InetSocketAddress("127.0.0.1", 47898), 0);
        ollama.createContext("/api/chat", x -> { try (x) {
            asked.add(new String(x.getRequestBody().readAllBytes(), java.nio.charset.StandardCharsets.UTF_8));
            byte[] b = asked.size() == 3 ? "{\"message\":{\"content\":\"Something new!\"}}".getBytes() : "{\"message\":{\"content\":\"<think>hm</think>Eilik: *waves* Beep,\\n \u00a7chi Alex! \ud83e\udd16\"}}".getBytes(java.nio.charset.StandardCharsets.UTF_8);
            x.sendResponseHeaders(asked.size() < 4 ? 200 : 500, b.length); x.getResponseBody().write(b);
        } });
        ollama.start();
        net.fabricmc.fabric.api.message.v1.ServerMessageEvents.GAME_MESSAGE.register((s, m, o) -> { if (m.getString().startsWith("<Eilik>")) said.add(m.getString()); });
        java.util.function.BiConsumer<ServerPlayer, String> write = (p, s) -> server.getPlayerList().broadcastChatMessage(net.minecraft.network.chat.PlayerChatMessage.system(s), p, net.minecraft.network.chat.ChatType.bind(net.minecraft.network.chat.ChatType.CHAT, p));
        check.accept(Chat.called("hi EILIK!") && Chat.called("hello everyone") && !Chat.called("eiliks and relikt"), "Eilik knows its name");
        check.accept(Chat.clean("word ".repeat(80)).length() < 150, "long answers are cut");
        check.accept(Chat.alike("Claude crashed into me twice, again!", "claude crashed into me twice again") && !Chat.alike("I love trains!", "I love dancing on snow!"), "the same answer is recognized");

        var alone = update("dance");
        var wrongKey = mcp("f".repeat(32), "{}"); var site = mcp(KEY, "{}", "Origin", "https://evil.example"); var junk = mcp(KEY, "nope");
        var list = mcp(KEY, "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"tools/list\"}"); var unknown = update("fly");
        ServerPlayer[] person = { null };
        h.runAfterDelay(20, () -> {
            check.accept(alone.join().body().contains("Waiting for you"), "Eilik waits when nobody is in the world");
            check.accept(wrongKey.join().statusCode() == 403, "wrong key is refused");
            var places = McpServer.keyPlaces(null, "/Launcher/home", "alex");
            check.accept(places.size() == 2 && places.get(1).startsWith("/Users/alex/Library") && McpServer.keyPlaces(null, "/Users/alex", "alex").size() == 1, "the key is also looked for in the real home folder");
            check.accept(site.join().statusCode() == 403, "websites are refused");
            check.accept(junk.join().statusCode() == 400, "junk is refused");
            check.accept(list.join().body().contains("eilik_update") && list.join().body().contains("magic"), "tools are listed");
            check.accept(unknown.join().body().contains("\"isError\":true"), "unknown actions are refused");
            person[0] = h.makeMockServerPlayerInLevel();
            Vec3 at = h.absoluteVec(new Vec3(3.5, 2, 3.5)); person[0].teleportTo(at.x, at.y, at.z); person[0].setGameMode(net.minecraft.world.level.GameType.SURVIVAL);
            BlockPos p = h.absolutePos(dance);
            person[0].gameMode.useItemOn(person[0], h.getLevel(), person[0].getMainHandItem(), InteractionHand.MAIN_HAND, new BlockHitResult(Vec3.atCenterOf(p), net.minecraft.core.Direction.UP, p, false));
            check.accept(!h.getBlockState(dance).getValue(ActionBlock.POWERED), "a normal player can't use an Eilik block");
        });
        net.minecraft.world.entity.monster.Zombie[] zombie = { null }; boolean[] feared = { false }, fell = { false }; double[] ran = { 0 };
        @SuppressWarnings("unchecked") CompletableFuture<HttpResponse<String>>[] tell = new CompletableFuture[1];
        boolean[] danced = { false }, slept = { false }, wrong = { false }; Vec3[] start = { null }; double[] moved = { 0 };
        for (int t = 30; t < 500; t += 10) { int now = t; h.runAfterDelay(t, () -> update(now < 200 ? "dance" : now < 330 ? "sleep" : "walk")); }
        for (int t = 40; t < 500; t++) { int now = t; h.runAfterDelay(t, () -> {
            boolean d = h.getBlockState(dance).getValue(ActionBlock.POWERED), s = h.getBlockState(sleep).getValue(ActionBlock.POWERED);
            danced[0] |= d; slept[0] |= s; if (now < 200 && s) wrong[0] = true;
            EilikPlayer e = EilikPlayer.find(server);
            if (e != null && now == 335) start[0] = e.position();
            if (e != null && start[0] != null) moved[0] = Math.max(moved[0], e.position().distanceTo(start[0]));
            if (now == 100) { check.accept(e != null && e.level() == h.getLevel(), "Eilik's player joined"); check.accept(server.getPlayerList().getPlayers().contains(e), "Eilik is in the player list"); }
            if (now == 105) {
                server.overworld().getDataStorage().set("eilik_memory", new Memory());      // the test world may remember the last test
                for (String news : new String[]{"Eilik was hit by the mountain railway", "Eilik was hit by the mountain railway", "Alex was hit by the mountain railway", "RACE OVER  Lauberhorn", " 3. Eilik  4:26.30", "<Siri> Eilik is silly"}) server.getPlayerList().broadcastSystemMessage(net.minecraft.network.chat.Component.literal(news), false);
                String story = Memory.of(server).story(), want = "\n- RACE OVER Lauberhorn, result: 3. you 4:26.30\n- You were hit by a train (2 times)";
                check.accept(story.equals(want), "Eilik remembers what happened to it, and only that" + story);
                Memory m = new Memory(); for (int i = 0; i < 40; i++) m.add("Eilik fell " + i); check.accept(m.story().lines().count() == 13 && m.story().startsWith("\n- You fell 39"), "old memories fade");
                try { var load = Memory.class.getDeclaredMethod("load", net.minecraft.nbt.CompoundTag.class); load.setAccessible(true); check.accept(((Memory) load.invoke(null, Memory.of(server).save(new net.minecraft.nbt.CompoundTag()))).story().equals(want), "memories are saved with the world"); } catch (ReflectiveOperationException x) { throw new RuntimeException(x); }
            }
            if (now == 110) write.accept(person[0], "what a nice day");
            if (now == 114) write.accept(person[0], "Eilik, how are you?");
            if (now == 116) write.accept(person[0], "eilik eilik eilik");
            if (now == 145) {
                check.accept(asked.size() == 1, "only a line with its name is answered, one at a time (" + asked.size() + ")");
                check.accept(!asked.isEmpty() && asked.get(0).contains("how are you?") && asked.get(0).contains("dancing") && asked.get(0).contains("You were hit by a train (2 times)"), "the model hears the line and the robot's mood");
                check.accept(said.equals(java.util.List.of("<Eilik> Beep, hi Alex!")), "the answer is in the chat, cleaned up " + said);
                try { Files.writeString(Path.of("asked.json"), asked.get(0)); } catch (Exception x) { throw new RuntimeException(x); }
            }
            if (now == 190) {
                check.accept(asked.size() == 3 && asked.get(1).contains("eilik eilik eilik"), "a line that came while Eilik was busy gets its turn (" + asked.size() + ")");
                check.accept(asked.get(1).contains("\"assistant\"") && !asked.get(2).contains("\"assistant\""), "the second try doesn't see the old answer");
                check.accept(said.size() == 2 && said.get(1).equals("<Eilik> Something new!"), "Eilik doesn't say the same thing twice " + said);
            }
            if (now == 200) write.accept(person[0], "hello everyone");
            if (now == 230) check.accept(asked.size() == 4 && said.size() == 3 && said.get(2).length() > 10, "without a working model there is still an answer " + said);
            if (now == 340) check.accept(!Screen.scared(), "Eilik isn't scared for no reason");
            if (now == 345 && e != null) { zombie[0] = h.spawnWithNoFreeWill(net.minecraft.world.entity.EntityType.ZOMBIE, new BlockPos(1, 2, 1)); zombie[0].setInvulnerable(true); Vec3 z = zombie[0].position(); e.teleportTo(z.x + 2, z.y, z.z + 2); }
            if (now == 365) tell[0] = update("walk");
            if (now == 375) check.accept(tell[0].isDone() && tell[0].join().body().contains("\"scared\":true"), "the robot is told about it");
            if (e != null && now > 345 && now < 385) { feared[0] |= Screen.scared(); ran[0] = Math.max(ran[0], e.distanceTo(zombie[0])); }
            if (now == 385) { check.accept(feared[0], "Eilik is scared of a zombie"); check.accept(ran[0] > 4, "and runs away (" + String.format("%.1f", ran[0]) + " blocks)"); zombie[0].discard(); }
            if (now == 415 && e != null) { check.accept(!Screen.scared(), "Eilik calms down"); check.accept(!tell[0].join().body().isEmpty(), "answers keep coming"); e.teleportTo(e.getX(), e.getY() + 25, e.getZ()); }
            if (now > 415 && now < 438) fell[0] |= Screen.scared();
            if (now == 438) check.accept(fell[0], "Eilik panics when it falls");
            if (now == 440 && e != null) { e.setInvulnerable(false); e.kill(); }
            if (now == 490) check.accept(e != null && e.isAlive(), "Eilik comes back after dying");
            if (now == 320) check.accept(e != null && e.getPose() == net.minecraft.world.entity.Pose.SLEEPING, "Eilik lies down when the robot sleeps");
        }); }
        h.runAfterDelay(500, () -> {
            check.accept(danced[0], "dancing used the Dance Block"); check.accept(slept[0], "sleeping used the Sleep Block"); check.accept(!wrong[0], "other blocks stayed off");
            check.accept(moved[0] > 1.5, "Eilik walks (" + String.format("%.1f", moved[0]) + " blocks)");
            check.accept(!h.getBlockState(dance).getValue(ActionBlock.POWERED), "the pulse ended");
            mcp(KEY, "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"eilik_leave\",\"arguments\":{}}}");
        });
        h.runAfterDelay(530, () -> {
            check.accept(EilikPlayer.find(server) == null && h.getLevel().players().stream().noneMatch(p -> p instanceof EilikPlayer), "Eilik left cleanly");
            check.accept(asked.size() == 4, "Eilik never answers itself"); ollama.stop(0);
            server.getPlayerList().remove(person[0]);
            if (problem[0] != null) h.fail(problem[0]); else h.succeed();
        });
    }
}
