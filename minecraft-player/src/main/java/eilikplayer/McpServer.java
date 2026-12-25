package eilikplayer;

import com.google.gson.JsonArray;
import com.google.gson.JsonElement;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;
import java.io.IOException;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.Base64;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.function.Supplier;
import net.minecraft.server.MinecraftServer;

/**
 * Eilik's own MCP server. It only listens on this computer, and only to the program that has the key,
 * which is Eilik Playroom speaking for the real robot.
 */
public final class McpServer {
    public static final int PORT = Integer.getInteger("eilik.mcpPort", 47832);
    private static final String KEY = "/Library/Application Support/Eilik Playroom/minecraft.key";
    private static boolean warned;

    /** Where the key can be. Some launchers give the game its own home folder, so the Mac user's real one is tried too. */
    static java.util.List<Path> keyPlaces(String set, String home, String user) {
        if (set != null) return java.util.List.of(Path.of(set));
        return java.util.stream.Stream.of(home + KEY, "/Users/" + user + KEY).distinct().map(Path::of).toList();
    }
    private final MinecraftServer game;
    private HttpServer http;
    private ExecutorService pool;

    McpServer(MinecraftServer game) { this.game = game; }

    void start() {
        try {
            http = HttpServer.create(new InetSocketAddress(InetAddress.getByName("127.0.0.1"), PORT), 8);
            pool = Executors.newFixedThreadPool(2, r -> { Thread t = new Thread(r, "Eilik MCP"); t.setDaemon(true); return t; });
            http.setExecutor(pool);
            http.createContext("/mcp", this::answer);
            http.start();
            EilikMod.LOG.info("Eilik's MCP server is ready");
        } catch (IOException e) { http = null; EilikMod.LOG.warn("Eilik can't join this world, because port {} is taken", PORT); }
    }

    void stop() { if (http != null) { http.stop(0); pool.shutdownNow(); http = null; } }

    private static boolean allowed(HttpExchange x) {
        if (x.getRequestHeaders().containsKey("Origin")) return false;          // web pages
        String host = x.getRequestHeaders().getFirst("Host"), auth = x.getRequestHeaders().getFirst("Authorization");
        if (host == null || !host.startsWith("127.0.0.1:") || auth == null) return false;
        boolean found = false;
        for (Path p : keyPlaces(System.getProperty("eilik.key"), System.getProperty("user.home"), System.getProperty("user.name"))) {
            try {
                String key = Files.readString(p).trim();
                found = true;
                if (key.length() >= 32 && MessageDigest.isEqual(("Bearer " + key).getBytes(StandardCharsets.UTF_8), auth.getBytes(StandardCharsets.UTF_8))) return true;
            } catch (IOException | RuntimeException e) { /* not there: try the next place */ }
        }
        if (!found && !warned) { warned = true; EilikMod.LOG.warn("Eilik wants to join, but its key wasn't found. Open Eilik Playroom on this Mac first."); }
        return false;
    }

    private void answer(HttpExchange x) throws IOException {
        try (x) {
            if (!allowed(x)) { x.sendResponseHeaders(403, -1); return; }
            if (!x.getRequestMethod().equals("POST")) { x.sendResponseHeaders(405, -1); return; }
            byte[] in = x.getRequestBody().readNBytes(20001);
            JsonObject out;
            if (in.length > 20000) { x.sendResponseHeaders(413, -1); return; }
            try { out = handle(JsonParser.parseString(new String(in, StandardCharsets.UTF_8)).getAsJsonObject()); }
            catch (RuntimeException e) { x.sendResponseHeaders(400, -1); return; }
            if (out == null) { x.sendResponseHeaders(202, -1); return; }
            byte[] b = out.toString().getBytes(StandardCharsets.UTF_8);
            x.getResponseHeaders().set("Content-Type", "application/json");
            x.sendResponseHeaders(200, b.length);
            x.getResponseBody().write(b);
        }
    }

    private JsonObject handle(JsonObject m) {
        JsonElement id = m.get("id");
        if (id == null || id.isJsonNull()) return null;
        JsonObject r = new JsonObject(), p = m.has("params") && m.get("params").isJsonObject() ? m.getAsJsonObject("params") : new JsonObject();
        r.addProperty("jsonrpc", "2.0"); r.add("id", id);
        switch (m.get("method").getAsString()) {
            case "initialize" -> r.add("result", JsonParser.parseString("{\"protocolVersion\":\"2025-06-18\",\"capabilities\":{\"tools\":{}},\"serverInfo\":{\"name\":\"eilik-minecraft-player\",\"version\":\"1.6.7\"}}"));
            case "ping" -> r.add("result", new JsonObject());
            case "tools/list" -> r.add("result", tools());
            case "tools/call" -> {
                JsonObject a = p.has("arguments") ? p.getAsJsonObject("arguments") : new JsonObject(), res = new JsonObject(), t = new JsonObject();
                String said = call(p.get("name").getAsString(), a);
                boolean bad = said.startsWith("!");
                if (!bad && Screen.scared()) { JsonObject more = new JsonObject(); more.addProperty("scared", true); res.add("structuredContent", more); }     // so the real robot can panic too
                t.addProperty("type", "text"); t.addProperty("text", bad ? said.substring(1) : said);
                JsonArray c = new JsonArray(); c.add(t); res.add("content", c); res.addProperty("isError", bad); r.add("result", res);
            }
            default -> { JsonObject e = new JsonObject(); e.addProperty("code", -32601); e.addProperty("message", "Method not found"); r.add("error", e); }
        }
        return r;
    }

    private static JsonObject tools() {
        String actions = "\"" + String.join("\",\"", Moves.ACTIONS) + "\"";
        return JsonParser.parseString("{\"tools\":[{\"name\":\"eilik_update\",\"description\":\"Tell the world what the real Eilik is doing now. Its player joins if needed and does the same. Send at least every few seconds, or the player leaves.\",\"inputSchema\":{\"type\":\"object\",\"required\":[\"action\"],\"properties\":{\"action\":{\"enum\":["
                + actions + "]},\"swing\":{\"type\":\"boolean\",\"description\":\"An arm just moved\"},\"head\":{\"type\":\"number\",\"minimum\":-1,\"maximum\":1},\"body\":{\"type\":\"number\",\"minimum\":-1,\"maximum\":1},\"screen\":{\"type\":\"string\",\"description\":\"The robot's 1024 byte screen in base64\"}}}},"
                + "{\"name\":\"eilik_leave\",\"description\":\"Eilik stops playing and leaves the world.\",\"inputSchema\":{\"type\":\"object\",\"properties\":{}}}]}").getAsJsonObject();
    }

    private static double number(JsonObject a, String k) { double d = a.has(k) ? a.get(k).getAsDouble() : 0; return Double.isFinite(d) ? Math.max(-1, Math.min(1, d)) : 0; }

    /** Answers that start with ! are errors. */
    private String call(String tool, JsonObject a) {
        switch (tool) {
            case "eilik_update" -> {
                String action = a.get("action").getAsString();
                if (!Moves.ACTIONS.contains(action)) return "!Unknown action. Use one of: " + String.join(", ", Moves.ACTIONS);
                byte[] dots = a.has("screen") ? Base64.getDecoder().decode(a.get("screen").getAsString()) : null;
                boolean swing = a.has("swing") && a.get("swing").getAsBoolean();
                double head = number(a, "head"), body = number(a, "body");
                return onServer(() -> {
                    EilikPlayer e = EilikPlayer.join(game);
                    if (e == null) return "!Waiting for you to join the world.";
                    e.news(action, swing, head, body);
                    if (dots != null) Screen.show(dots);
                    return action;
                });
            }
            case "eilik_leave" -> { return onServer(() -> { EilikPlayer.leave(game); return "left"; }); }
            default -> { return "!Unknown tool"; }
        }
    }

    private String onServer(Supplier<String> what) {
        try { return game.submit(what).get(2, TimeUnit.SECONDS); }
        catch (java.util.concurrent.TimeoutException e) { return "!The game is paused."; }
        catch (Exception e) { EilikMod.LOG.warn("Eilik's request failed", e); return "!Something went wrong in the game."; }
    }
}
