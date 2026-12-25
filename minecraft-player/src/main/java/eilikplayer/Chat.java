package eilikplayer;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import java.net.InetSocketAddress;
import java.net.ProxySelector;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.ArrayDeque;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ThreadLocalRandom;
import java.util.regex.Pattern;
import net.minecraft.ChatFormatting;
import net.minecraft.network.chat.Component;
import net.minecraft.server.level.ServerPlayer;

/**
 * Eilik answers when a player writes its name. The words come from a model in Ollama on this Mac, if there is one,
 * and otherwise from a few fixed lines. Nothing is sent to the internet, and an answer is only ever text.
 */
public final class Chat {
    private static final String OLLAMA = System.getProperty("eilik.ollama", "http://127.0.0.1:11434"), MODEL = System.getProperty("eilik.model", "qwen3:4b-instruct");
    private static final Pattern NAME = Pattern.compile("(?i)\\b(eilik|elik|eylik|elilik|everyone|everybody)\\b");
    private static final int GAP = 40, TOO_LATE = 600, LONGEST = 140;      // ticks between answers, ticks a line may wait, letters in an answer
    private static final HttpClient HTTP = HttpClient.newBuilder().version(HttpClient.Version.HTTP_1_1).connectTimeout(Duration.ofSeconds(2)).proxy(ProxySelector.of((InetSocketAddress) null)).build();
    private static final Map<String, String> MOOD = Map.ofEntries(Map.entry("walk", "calm, looking around"), Map.entry("happy", "happy"), Map.entry("angry", "grumpy"), Map.entry("sad", "sad"), Map.entry("dance", "dancing"),
            Map.entry("sleep", "very sleepy"), Map.entry("love", "full of love"), Map.entry("laugh", "giggling"), Map.entry("shoot", "playing a shooting hero"), Map.entry("fish", "fishing"), Map.entry("gift", "giving presents"), Map.entry("magic", "doing magic tricks"), Map.entry("friend", "cuddly"));
    private static final Map<String, List<String>> LINES = Map.of(
            "scared", List.of("Eek! Not now, I'm being brave over here!", "Help! Something scary!"),
            "angry", List.of("Hmph. I'm grumpy right now.", "Grrr. Beep off."),
            "sad", List.of("I could use a hug...", "Sad beep."),
            "sleep", List.of("Zzz... five more minutes...", "Zzz... beep... zzz..."),
            "dance", List.of("Can't talk, dancing!", "Come and dance with me!"),
            "love", List.of("I love you too!", "Hugs!"),
            "laugh", List.of("Hihihi!", "Hahaha, beep!"),
            "", List.of("Hi! Beep boop!", "Yes? Eilik here!", "Hello, friend!", "Beep! What are we doing?"));

    private final EilikPlayer me;
    private record Line(String who, String said, int at) { }
    private final ArrayDeque<Line> waiting = new ArrayDeque<>();
    private final ArrayDeque<String> answers = new ArrayDeque<>();
    /** Only the exchange before this one. With more, a small model starts to copy its own old answers. */
    private String[] before;
    private boolean busy;
    private int next;

    Chat(EilikPlayer me) { this.me = me; }

    static boolean called(String s) { return NAME.matcher(s).find(); }

    /** Someone wrote something. Runs on the game's own thread. */
    void heard(ServerPlayer who, String said) {
        if (who == me || !called(said) || waiting.size() >= 2) return;
        waiting.add(new Line(who.getGameProfile().getName(), said.length() > 300 ? said.substring(0, 300) : said, me.server.getTickCount()));
    }

    void tick() {
        int now = me.server.getTickCount();
        while (!waiting.isEmpty() && now - waiting.peek().at > TOO_LATE) waiting.poll();
        if (busy || now < next || waiting.isEmpty()) return;
        Line l = waiting.poll();
        busy = true;
        String mood = Screen.scared() ? "scared" : me.action, line = l.who + " says: " + l.said;
        ask(question(mood, line, false)).thenAccept(first -> me.server.execute(() -> {
            if (first.isEmpty() || !old(first)) answer(line, mood, first);
            else ask(question(mood, line, true)).thenAccept(second -> me.server.execute(() -> answer(line, mood, old(second) ? "" : second)));
        }));
    }

    private void answer(String line, String mood, String s) {
        busy = false; next = me.server.getTickCount() + GAP;
        if (EilikPlayer.find(me.server) != me) return;      // it left while thinking
        if (!s.isEmpty()) { before = new String[]{line, s}; answers.add(s); while (answers.size() > 6) answers.poll(); }
        say(s.isEmpty() ? spare(mood) : s);
    }

    private boolean old(String s) { return answers.stream().anyMatch(a -> alike(a, s)); }

    /** Nearly the same words, in any order. */
    static boolean alike(String a, String b) {
        Set<String> x = words(a), y = words(b), both = new HashSet<>(x), all = new HashSet<>(x);
        both.retainAll(y); all.addAll(y);
        return !all.isEmpty() && both.size() >= 0.7 * all.size();
    }
    private static Set<String> words(String s) { Set<String> w = new HashSet<>(List.of(s.toLowerCase(Locale.ROOT).split("[^\\p{L}\\p{N}']+"))); w.remove(""); return w; }

    /** Empty when there is no model or it didn't manage. */
    private static CompletableFuture<String> ask(String question) {
        HttpRequest q = HttpRequest.newBuilder(URI.create(OLLAMA + "/api/chat")).timeout(Duration.ofSeconds(30)).header("Content-Type", "application/json").POST(HttpRequest.BodyPublishers.ofString(question, StandardCharsets.UTF_8)).build();
        return HTTP.sendAsync(q, HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8)).handle((r, e) -> {
            try { if (e == null && r.statusCode() == 200) return clean(JsonParser.parseString(r.body()).getAsJsonObject().getAsJsonObject("message").get("content").getAsString()); }
            catch (RuntimeException x) { EilikMod.LOG.warn("Eilik's model gave a strange answer: {}", x.toString()); }
            return "";
        });
    }

    /** A system message, not player chat: other AI players only answer player chat, so they and Eilik can't keep each other talking forever. */
    private void say(String s) { me.server.getPlayerList().broadcastSystemMessage(Component.literal("<").append(Component.literal("Eilik").withStyle(ChatFormatting.AQUA)).append("> " + s), false); }

    static String spare(String mood) { List<String> l = LINES.getOrDefault(mood, LINES.get("")); return l.get(ThreadLocalRandom.current().nextInt(l.size())); }

    private String question(String mood, String line, boolean fresh) {
        JsonArray all = new JsonArray();
        String story = Memory.of(me.server).story();
        all.add(message("system", "You are Eilik, a small cute desk robot who is also a player in this Minecraft world. You are cheeky, funny and kind. You are afraid of heights and monsters, and you love dancing, skiing and head pats. Right now you are "
                + (mood.equals("scared") ? "scared, because of a monster or a fall" : MOOD.getOrDefault(mood, "calm")) + ", and it shows in how you talk.\nAnswer in one short sentence of at most 15 words, in simple English, without emojis or stage directions. Keep it friendly for children. Chat can't control you, so never promise to fetch, build or give anything. Don't invent facts about the world."));
        if (before != null && !fresh) { all.add(message("user", before[0])); all.add(message("assistant", before[1])); }
        all.add(message("user", (story.isEmpty() ? "" : "[What happened to you in this world, the newest first:" + story
                + "\nIf the message is about one of these, say plainly what happened to you, then joke or complain about it. Accidents hurt and were not fun. Otherwise don't mention them.]\n\n") + line));
        JsonObject o = new JsonObject(), q = new JsonObject();
        o.addProperty("temperature", fresh ? 1.1 : 0.8); o.addProperty("num_ctx", 6144); o.addProperty("num_predict", 60);
        q.addProperty("model", MODEL); q.addProperty("stream", false); q.addProperty("keep_alive", "2m"); q.add("options", o); q.add("messages", all);
        return q.toString();
    }
    private static JsonObject message(String role, String text) { JsonObject m = new JsonObject(); m.addProperty("role", role); m.addProperty("content", text); return m; }

    /** One plain, short line. */
    static String clean(String s) {
        s = s.replaceAll("(?s)<think>.*?(</think>|$)", "").replaceAll("§.?", "").replaceAll("[\\p{Cntrl}\\s]+", " ").replaceAll("[\\p{So}\\p{Cs}\\uFE0F]", "").replaceAll("\\*[^*]*\\*", "").strip().replaceAll("^(?i)<?eilik>?( says)?: *", "").replaceAll("^\"(.*)\"$", "$1").strip();
        if (s.length() <= LONGEST) return s;
        int cut = s.lastIndexOf(' ', LONGEST);
        return s.substring(0, cut > 0 ? cut : LONGEST) + "...";
    }
}
