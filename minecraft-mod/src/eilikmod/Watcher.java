package eilikmod;

import java.net.HttpURLConnection;
import java.net.Proxy;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.Executor;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicReference;

/** Looks at the game ten times a second, or four times on a slow computer, and tells Eilik Playroom, which must be running on this computer. */
public final class Watcher implements Runnable {
    private static final AtomicBoolean STARTED = new AtomicBoolean();
    private final int port = Integer.getInteger("eilik.port", 47831);
    private long quietUntil;
    /** Slow computers get a rest: -Deilik.light=true or false decides, otherwise two processor cores or fewer count as slow. */
    private final int pause = Boolean.parseBoolean(System.getProperty("eilik.light", String.valueOf(Runtime.getRuntime().availableProcessors() <= 2))) ? 250 : 100;

    public static void start() {
        if (!STARTED.compareAndSet(false, true)) return;
        Thread t = new Thread(new Watcher(), "Eilik");
        t.setDaemon(true);
        t.start();
    }

    private static void say(String s) { System.out.println("[Eilik] " + s); }

    @Override public void run() {
        Game game;
        try { game = new Game(Watcher.class.getClassLoader()); }
        catch (Throwable e) { say("This Minecraft version isn't supported, so Eilik stays out of it: " + e); return; }
        say("Ready. Open Eilik Playroom and turn on \"Let Minecraft and AI apps control Eilik\".");
        Reactions reactions = new Reactions();
        AtomicReference<Snapshot> seen = new AtomicReference<>();
        AtomicBoolean asked = new AtomicBoolean();
        int errors = 0;
        AtomicReference<Throwable> problem = new AtomicReference<>();
        while (true) {
            try {
                Thread.sleep(pause);
                Object client = game.client();
                if (client == null) continue;
                if (asked.compareAndSet(false, true)) {
                    ((Executor) client).execute(() -> {
                        try { seen.set(game.read(client)); } catch (Throwable e) { problem.set(e); } finally { asked.set(false); }
                    });
                }
                Throwable bad = problem.getAndSet(null);
                if (bad != null) throw bad;
                Snapshot s = seen.getAndSet(null);
                if (s == null) continue;
                String what = reactions.next(s, System.currentTimeMillis());
                if (what != null) send(what);
                errors = 0;
            } catch (InterruptedException e) {
                return;
            } catch (Throwable e) {
                if (++errors == 20) { say("Stopped after repeated problems: " + e); return; }
            }
        }
    }

    private void send(String json) {
        if (System.currentTimeMillis() < quietUntil) return;
        try {
            HttpURLConnection c = (HttpURLConnection) new URL("http://127.0.0.1:" + port + "/v1/act").openConnection(Proxy.NO_PROXY);
            c.setConnectTimeout(400);
            c.setReadTimeout(1500);
            c.setRequestMethod("POST");
            c.setRequestProperty("Content-Type", "application/json");
            c.setDoOutput(true);
            c.getOutputStream().write(json.getBytes(StandardCharsets.UTF_8));
            c.getResponseCode();
            c.disconnect();
        } catch (java.io.IOException e) {
            quietUntil = System.currentTimeMillis() + 5000;     // the app isn't open: try again later
        }
    }
}
