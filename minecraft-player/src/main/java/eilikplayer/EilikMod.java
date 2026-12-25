package eilikplayer;

import java.util.LinkedHashMap;
import java.util.Map;
import net.fabricmc.api.ModInitializer;
import net.fabricmc.fabric.api.event.lifecycle.v1.ServerLifecycleEvents;
import net.fabricmc.fabric.api.message.v1.ServerMessageEvents;
import net.fabricmc.fabric.api.itemgroup.v1.FabricItemGroup;
import net.minecraft.core.Registry;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.network.chat.Component;
import net.minecraft.resources.ResourceLocation;
import net.minecraft.world.item.BlockItem;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

public final class EilikMod implements ModInitializer {
    public static final String ID = "eilikplayer";
    public static final Logger LOG = LoggerFactory.getLogger("Eilik");
    /** One block for each thing Eilik can be doing. The app uses the same names. */
    public static final Map<String, ActionBlock> BLOCKS = new LinkedHashMap<>();
    private static McpServer mcp;

    public static ResourceLocation id(String path) { return new ResourceLocation(ID, path); }

    @Override public void onInitialize() {
        for (String a : Moves.ACTIONS) {
            ActionBlock b = Registry.register(BuiltInRegistries.BLOCK, id(a + "_block"), new ActionBlock(a));
            Registry.register(BuiltInRegistries.ITEM, id(a + "_block"), new BlockItem(b, new Item.Properties()));
            BLOCKS.put(a, b);
        }
        Registry.register(BuiltInRegistries.CREATIVE_MODE_TAB, id("blocks"), FabricItemGroup.builder().title(Component.translatable("itemGroup.eilikplayer"))
                .icon(() -> new ItemStack(BLOCKS.get("dance"))).displayItems((p, out) -> BLOCKS.values().forEach(out::accept)).build());
        ServerLifecycleEvents.SERVER_STARTED.register(s -> { mcp = new McpServer(s); mcp.start(); });
        ServerMessageEvents.CHAT_MESSAGE.register((m, who, how) -> { EilikPlayer e = EilikPlayer.find(who.server); if (e != null) e.chat.heard(who, m.signedContent()); });
        ServerMessageEvents.GAME_MESSAGE.register((s, m, overlay) -> { if (!overlay) Memory.heard(s, m); });
        ServerLifecycleEvents.SERVER_STOPPING.register(s -> { if (mcp != null) mcp.stop(); mcp = null; EilikPlayer.leave(s); });
    }
}
