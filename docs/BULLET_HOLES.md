# Bullet holes in Model Hotloader 2.4.1

Shots and blasts can tear clothing on imported characters in the normal game renderer, Vulkan and RTX Remix. Update the [Workshop add-on](https://steamcommunity.com/sharedfiles/filedetails/?id=3810025467) and install a complete [2.4.1 native download](https://github.com/SheepyLord/Gmod-Model-Hotloader-with-Vulkan/releases/tag/2.4.1). The Workshop update alone cannot add drawing support to older binaries.

## Playing with both editions

On Windows, install the `win64-opengl-remix` ZIP if you also use [RTX Remix for Garry's Mod](https://steamcommunity.com/sharedfiles/filedetails/?id=3829070317). Keep both subscriptions and the standalone files. Restart the game after changing editions.

| Current start | Which Hotloader draws the character | How holes are drawn |
| --- | --- | --- |
| Normal game, including standalone Vulkan | Standalone | The affected faces are cut around the shot |
| RTX Remix active | Included with RTX | Remix applies damage masks to the affected faces |
| Remix off, loader disabled or RTX package removed | Standalone | Mesh cuts resume automatically |

Save or duplicate a damaged character before closing the map to carry its hits over. A newly spawned copy starts whole. Both editions keep the original hit positions and the pose of the cloth. Lighting, fine edges and the material visible through an opening can look different between renderers.

## Controls

Open **Q → External Models → Physics & Performance → Bullet holes**. The host chooses whether shots and blasts can tear clothing and which kinds of characters take hits. The default part selection protects the face, eyes, hair and skin. To change which parts tear on a particular model, choose the per-character option and use the character's right-click menu.

Each player controls visibility, size, edge roughness, inner layers and how many holes to display. **Show holes on this computer** hides and restores the existing hits. **Clear all holes** removes them. When the host clears them, the server also clears the hit records used for future saves and duplicates.

| Edge detail in vanilla | Corresponding mask size in RTX |
| --- | --- |
| Automatic, medium in vanilla | Follows the active RTX graphics preset |
| Low | 512 × 512 |
| Medium | 1024 × 1024 |
| High | 2048 × 2048 |

## Implementation and checks

The [server and client code](../addon/lua/mmdhl/damage.lua) keeps the same version 2 entity modifier and network format in both editions. The [native hit search](../native/damage.cpp) uses the posed surface, material selection and hit depth. In vanilla the [mesh code](../native/damage_mesh.cpp) merges overlapping contours on each original triangle and keeps the surviving pieces as weights on that triangle's corners. The [renderer](../native/renderer.cpp) interpolates the current positions, normals, tangents and texture coordinates. Other faces continue using the original model buffers. No model or material file is edited.

The [native tests](../tests/damage_tests.cpp) measure removed area, test a 64-shot burst, restore an earlier hit on a moving model and replay the saved cloth data in both directions. [Draw-range tests](../tests/light_overlap_tests.cpp) cover the shared, frozen and hardware-skinned paths. The [Lua scenarios](../tests/scenarios/damage.lua) check settings, hit delivery, replay and a vanilla start with stale RTX settings.

For a release check, fire at an imported character in single player. Save the damaged character. Hide and show holes, then load the save in the other edition. Repeat in the opposite direction. Confirm the current renderer is selected with the loader disabled and after uninstalling it. Check the settings page with the previous native files as well.
