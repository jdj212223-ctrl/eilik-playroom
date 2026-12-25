package eilikmod;
public final class FabricEntry implements net.fabricmc.api.ClientModInitializer {
    @Override public void onInitializeClient() { Watcher.start(); }
}
