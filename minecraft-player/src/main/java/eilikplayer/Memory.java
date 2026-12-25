package eilikplayer;

import java.util.ArrayList;
import java.util.List;
import java.util.regex.Pattern;
import net.minecraft.nbt.CompoundTag;
import net.minecraft.nbt.ListTag;
import net.minecraft.nbt.Tag;
import net.minecraft.network.chat.Component;
import net.minecraft.server.MinecraftServer;
import net.minecraft.world.level.saveddata.SavedData;

/** What happened to Eilik in this world, taken from the messages the game shows to everyone. Saved with the world. */
public final class Memory extends SavedData {
    private static final Pattern NAME = Pattern.compile("\\bEilik\\b"), DULL = Pattern.compile("(joined|left) the game$|\\bstopped playing\\b"), PLACE = Pattern.compile("^\\d+\\. .*");
    private static final int MOST = 12, LONGEST = 160;
    private record Event(String text, int times) { }
    private final List<Event> events = new ArrayList<>();
    private String race = "";

    public static Memory of(MinecraftServer s) { return s.overworld().getDataStorage().computeIfAbsent(Memory::load, Memory::new, "eilik_memory"); }

    private static Memory load(CompoundTag t) {
        Memory m = new Memory();
        for (Tag x : t.getList("events", Tag.TAG_COMPOUND)) m.events.add(new Event(((CompoundTag) x).getString("text"), Math.max(1, ((CompoundTag) x).getInt("times"))));
        return m;
    }
    @Override public CompoundTag save(CompoundTag t) {
        ListTag l = new ListTag();
        for (Event e : events) { CompoundTag c = new CompoundTag(); c.putString("text", e.text); c.putInt("times", e.times); l.add(c); }
        t.put("events", l);
        return t;
    }

    static void heard(MinecraftServer s, Component message) {
        String line = message.getString().replaceAll("[\\p{Cntrl}\\s]+", " ").strip();
        if (s.isSameThread()) of(s).add(line); else s.execute(() -> of(s).add(line));
    }

    void add(String line) {
        if (line.startsWith("RACE OVER")) { race = line; return; }
        if (line.startsWith("<") || !NAME.matcher(line).find() || DULL.matcher(line).find()) return;      // chat, other people's news, coming and going
        if (PLACE.matcher(line).matches() && !race.isEmpty()) line = race + ", result: " + line;
        if (line.length() > LONGEST) line = line.substring(0, LONGEST);
        int times = 1;
        for (int i = 0; i < events.size(); i++) if (events.get(i).text.equals(line)) { times += events.remove(i).times; break; }
        events.add(new Event(line, times));
        while (events.size() > MOST) events.remove(0);
        setDirty();
    }

    /** "Eilik was hit by the mountain railway" becomes "You were hit by a train": small models take that more seriously. */
    static String toYou(String s) {
        if (s.startsWith("Eilik ")) s = s.replaceAll("\\btheir\\b", "your").replaceFirst("^Eilik was\\b", "You were").replaceFirst("^Eilik has\\b", "You have").replaceFirst("^Eilik\\b", "You");
        return s.replaceAll("\\bEilik\\b", "you").replace("the mountain railway", "a train");
    }

    /** For the model, the newest first. Empty when nothing happened yet. */
    String story() {
        StringBuilder b = new StringBuilder();
        for (int i = events.size() - 1; i >= 0; i--) { Event e = events.get(i); b.append("\n- ").append(toYou(e.text)).append(e.times > 1 ? " (" + e.times + " times)" : ""); }
        return b.toString();
    }
}
