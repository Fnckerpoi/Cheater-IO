package com.turboio.addon;

/** Candidate identities and measured compatibility values used by the Android OTA pipeline. */
final class OtaFirmwareCatalog {
    private static final String[] NO_DEVICE_EVIDENCE = {};
    private static final String[] READBACK_10412 = {"Strix OS 1.0.4.12"};
    private static final String[] READBACK_10505 = {"Strix OS 1.0.5.5", "Strix OS 1.0.4.12"};
    private static final String[] READBACK_10611 = {"Strix OS 1.0.6.11"};
    private static final String[] READBACK_10715 = {"Strix OS 1.0.7.15"};
    private static final String[] READBACK_10722 = {"Strix OS 1.0.7.22"};
    private static final String[] READBACK_10813 = {"Strix OS 1.0.8.13"};
    private static final String[] READBACK_10822 = {"Strix OS 1.0.8.22"};

    private static final OtaProfile.Discovery DISCOVERY_10412 = new OtaProfile.Discovery("0100040012", 100040012, "01.00.04.0012");
    private static final OtaProfile.Discovery DISCOVERY_10505 = new OtaProfile.Discovery("0100050005", 100050005, "01.00.04.0012", "01.00.05.0005");
    private static final OtaProfile.Discovery DISCOVERY_10611 = new OtaProfile.Discovery("0100060011", 100060011, "01.00.06.0011");
    private static final OtaProfile.Discovery DISCOVERY_10715 = new OtaProfile.Discovery("0100070015", 100070015, "01.00.07.0015");
    private static final OtaProfile.Discovery DISCOVERY_10722 = new OtaProfile.Discovery("0100070022", 100070022, "01.00.07.0022");
    private static final OtaProfile.Discovery DISCOVERY_10813 = new OtaProfile.Discovery("0100080013", 100080013, "01.00.08.0013");
    private static final OtaProfile.Discovery DISCOVERY_10822 = new OtaProfile.Discovery("0100080022", 100080022, "01.00.08.0022");

    private static final OtaProfile.ManifestBaseline TAP1_ORIGINAL_MANIFEST = new OtaProfile.ManifestBaseline(
            9466560, "9156b9419c3557e9bd72dc61692d0b4b", "1619382c8f0b69f68ba9b8d346017a2e42dcf7518b5d29fc348659e5eaebed2c");
    private static final OtaProfile.ManifestBaseline TVP2_ORIGINAL_MANIFEST = new OtaProfile.ManifestBaseline(
            7208648, "0246c12a118e8589593fdd053fddb292", "db67ff62cf58350ef3f781a502c0c20bc378bf6d01272b3cce38494386b374f0");

    static OtaProfile[] load() {
        OtaProfile TAP1 = new OtaProfile(
                "TurboIO-TAP1-TEST-01.zip", null, "Strix_OS_1.0.4.12",
                READBACK_10412, DISCOVERY_10412, TAP1_ORIGINAL_MANIFEST,
                "TAP1-TEST-01", "Strix OS 1.0.4.12", "TAP1-TEST-01 · 菜单显示TEST",
                9320672, 9590856, "5ef21d8c18501d03fad6edee4fe039649cb567352e30dbd234081ecf97140afa", new String[]{
                "OtaFileInfo.json 2515 6bad48f6b3ce289bbd104c8cdc9ee219d872ba6e0d331ea3f6843bf2aeaf53b5",
                "cb_fw_venus.bin 114592 8799f12071bdac082218e3601c24ab0989275fc2f7db74e37b8314a225c2cf7d",
                "fac_test_img.bin 1821552 18eb0901c3e0daeae48dd5f015252b6931ea7368f0160c2c985c4e74296d17eb",
                "images.bin 324283 192fefaa70545856884c89a9186e3f86d8f99a0738b201e116a11bc63011c158",
                "lotties.bin 651481 ad66d83a3394034f825a12769aad292fc03e59fa865fe06bc43536b918a0b32b",
                "nuttx_ap.bin 9590856 65e0a5312361ec785eb9ab1659badf182765f4054d4d95fef4c61ceb49dfa4b4",
                "nuttx_apc1.bin 1420248 97d56ffc6dd575ad3d8bf7739d49e491ad7e4a959db8770b653f5302e171fb5c",
                "nuttx_audio.bin 1461920 549a72c032595e3829da7d63b7e1fd13cceda1a55dfefa7a7cad02db5a9b42ab",
                "nuttx_bth.bin 1160160 a8f4594868bffbd3bc08a38d1f3899571608e2d57869d147de3d06f3e4f7a12a",
                "ota_installer_progress.bin 5616 6fd65d296a667e1a7d94ec129adfd26458a4008ef403b331f855192c36eb3e3f",
                "pil_algo_up_demo_nand.dll 504388 e266726fe055ac6ec6f785a9440e8da7421402f2b4d3d7889039ad9b94e119c2",
                "pil_algo_vad_demo.dll 433432 7ac5b5191202adea20c62642987fa0049024dde9c386ba6cd08a1f29ddd5c92c",
                "pil_algo_wakeup_dll_nand.dll 287560 d1594cb8658b228e52c2606d02f1eab696d35a11ed42ddcb725e76a745f5550f",
                "rives.bin 689431 836bc019f7152890b94cafafe2edaa024f317526318349f7833319e41158b104",
                "smf.json 23510 2713dc3a302a65c101fa981500cd8b217766c526b6045bf02db5e9e6763d076d"
                });

        OtaProfile TVP2 = new OtaProfile(
                "StrixOS-1.0.5.5-TurboIO-TVP2-CANDIDATE-NOT-APPROVED.zip", null, "Strix_OS_1.0.5.5",
                READBACK_10505, DISCOVERY_10505, TVP2_ORIGINAL_MANIFEST,
                "TVP2", "Strix OS 1.0.5.5", "TVP2 · 清晰投屏与仪表盘兼容",
                8861428, 7435336, "154f0f8e68a69b8fb93f869e423081ee43969bf09c5174e8dbeac192c1047c11", new String[]{
                "OtaFileInfo.json 2700 843304cf0db0f6061002652952924867cf03051961db5d6dc7ddff043ea7d05b",
                "bt_controller.bin 625364 0060cc360b04577e8f5ce8f5d54fabde6103a6fef5a1a052260097920165a0c6",
                "cb_fw_venus.bin 114592 8799f12071bdac082218e3601c24ab0989275fc2f7db74e37b8314a225c2cf7d",
                "fac_test_img.bin 1821552 18eb0901c3e0daeae48dd5f015252b6931ea7368f0160c2c985c4e74296d17eb",
                "images.bin 383431 219ba2f7935850a059ac7e6a1ffa181056ce70891501db28238940dfbdc44cc5",
                "lotties.bin 651481 ad66d83a3394034f825a12769aad292fc03e59fa865fe06bc43536b918a0b32b",
                "nuttx_ap.bin 7435336 66a2d04faa751c87f830ff324c1d9f9eb96a969ba2c65b37170cc82585970586",
                "nuttx_apc1.bin 1423532 40ea15260a56b6c642120b3234a871662d0e74709deab14cda64be0949dacb40",
                "nuttx_audio.bin 1461920 549a72c032595e3829da7d63b7e1fd13cceda1a55dfefa7a7cad02db5a9b42ab",
                "nuttx_bth.bin 1189216 d48cb821f30045ea681cae0bfdab766c6d02be6f7b2bd5a75e1c41dc127d1a30",
                "ota_installer_progress.bin 5616 6fd65d296a667e1a7d94ec129adfd26458a4008ef403b331f855192c36eb3e3f",
                "pil_algo_up_demo_nand.dll 504388 e266726fe055ac6ec6f785a9440e8da7421402f2b4d3d7889039ad9b94e119c2",
                "pil_algo_vad_demo.dll 433900 a3253e86dcdcb92a4d0d32fb4a0800da8761138c021a93d1c1dbca51268b66a2",
                "pil_algo_wakeup_dll_nand.dll 287560 d1594cb8658b228e52c2606d02f1eab696d35a11ed42ddcb725e76a745f5550f",
                "rives.bin 689431 836bc019f7152890b94cafafe2edaa024f317526318349f7833319e41158b104",
                "smf.json 23510 2713dc3a302a65c101fa981500cd8b217766c526b6045bf02db5e9e6763d076d"
                });

        OtaProfile TMG4_10611 = new OtaProfile(
                "StrixOS-1.0.6.11-TurboIO-TMG4-OFFLINE-CANDIDATE.zip", null, "Strix_OS_1.0.6.11",
                READBACK_10611, DISCOVERY_10611, null,
                "TMG4-10611", "Strix OS 1.0.6.11", "TMG4-10611 · Strix OS 1.0.6.11 · 离线候选",
                9538901, 8125128, "554c897a995ed4dafd9d2d8ae11317398de8c927f618897fa1aa9a1b8a47f26e", new String[]{
                "OtaFileInfo.json 2886 6adf9203ea2d56ef9f0acf7bae09d3cce20ae05e9511641020019f33b8f5ccb0",
                "amap_rtos_sdk 775548 a14c47776864b5786bf61e4c37e159259c8d7c9b94ad6664e4526eadc445574a",
                "bt_controller.bin 632384 dd935af210755d94c43995c62d9ec03e469157cd14965b1642c83d2f1daa440b",
                "cb_fw_venus.bin 114592 8799f12071bdac082218e3601c24ab0989275fc2f7db74e37b8314a225c2cf7d",
                "fac_test_img.bin 1821552 18eb0901c3e0daeae48dd5f015252b6931ea7368f0160c2c985c4e74296d17eb",
                "images.bin 390937 404ae1d33592db7592467b24bc29c1c783260fb7cf53f4be22838097f38fa501",
                "lotties.bin 661305 a8b5fa78e57775a025d90aa94d41245495a555c7ca4399b226b515bc03997162",
                "nuttx_ap.bin 8125128 53d98bf5eeb0944da6e0f6fe85bb66cfb149fb362b8ba1593101950136380b05",
                "nuttx_apc1.bin 1442112 c24794d051df5803152fac770051374aff4bd34f6d41ef8ab39853e7b4d05ba9",
                "nuttx_audio.bin 1461920 549a72c032595e3829da7d63b7e1fd13cceda1a55dfefa7a7cad02db5a9b42ab",
                "nuttx_bth.bin 1250856 1fd910ea03124cd26d010c3ea3ef6a1b68dc61bd6283dcd07d2ad744d28759ec",
                "nuttx_ota.bin 536384 016cdd0ba9424512c9669d229b7c81d94eebdb24e15ba3c1c7b461ca32f2bc1a",
                "ota_installer_progress.bin 5616 6fd65d296a667e1a7d94ec129adfd26458a4008ef403b331f855192c36eb3e3f",
                "pil_algo_up_demo_nand.dll 504388 e266726fe055ac6ec6f785a9440e8da7421402f2b4d3d7889039ad9b94e119c2",
                "pil_algo_vad_demo.dll 433900 0153a5a8e6b69ca0b9dd4cc742d45a758351d8209e604f38dbfe046c31f29f01",
                "pil_algo_wakeup_dll_nand.dll 287560 d1594cb8658b228e52c2606d02f1eab696d35a11ed42ddcb725e76a745f5550f",
                "smf.json 23556 43998e7acf06c8f9bc39635655d79120b7061a46f7b23f791f8699536f81836d"
                });

        OtaProfile CROWN2_10715 = new OtaProfile(
                "T10715-CROWN2-public-ip-ececwxwv-lab.zip", "T10715-CROWN2-1.0.7.15-lab.zip", "Strix_OS_1.0.7.15",
                READBACK_10715, DISCOVERY_10715, null,
                "T10715-CROWN2", "Strix OS 1.0.7.15", "CROWN2 · Strix OS 1.0.7.15",
                10670274, 9397832, "30b3d061a165f9c5c2179c01638cc89e003c05b177fcc5b27d8ae9afad1a6684", new String[]{
                "OtaFileInfo.json 3554 b9d166e6a95ed138b538ce51d96e0c6563440db5b555e6b08ec3b59a1deca604",
                "amap_rtos_sdk 775548 a14c47776864b5786bf61e4c37e159259c8d7c9b94ad6664e4526eadc445574a",
                "bt_controller.bin 613996 180613fd6999479576e11fe30fba8e40b753c07fe14e641b7b643223cfadcf8b",
                "cb_fw_venus.bin 114592 8799f12071bdac082218e3601c24ab0989275fc2f7db74e37b8314a225c2cf7d",
                "com.rayneo.gold_miner.rnp 261696 a3d9eaad28b2685f2b8a5a1e61eb815ac51e322fcd8692ef08df30ebf75087c7",
                "com.rayneo.mini_block.rnp 175680 90ac95306e95fad36a7e102db5c34203f1dc871689db24bf546ba8a3f5f269a2",
                "com.rayneo.virtual_pet.rnp 284224 e882ff9ae73380f92723cc918a1af0ed3e398e0332b7c0ece612f8be63567e8b",
                "fac_test_img.bin 1821552 18eb0901c3e0daeae48dd5f015252b6931ea7368f0160c2c985c4e74296d17eb",
                "images.bin 450307 7dbcdb1ea6d299e22d162b83090425490cdbf5539334faefbbc3055bbd0cf820",
                "lotties.bin 757200 1a8df3b76a77d306f77e323b539f8531d99a52173634bacedca5c0e497b6b537",
                "nuttx_ap.bin 9397832 6ca9a275bea3835d40a6cc46efce2c4426c3f343f66667e8d7899029778d17ff",
                "nuttx_apc1.bin 1443144 9ab171cfffeaaa1a3f2bbad1e754cfaf62b78778e3ae94283426e1b7a80d7184",
                "nuttx_audio.bin 1461920 549a72c032595e3829da7d63b7e1fd13cceda1a55dfefa7a7cad02db5a9b42ab",
                "nuttx_bth.bin 1279220 854278b7808d7b3f76147ea29e23b0d92186fb81e427590a916ca312f63c697b",
                "nuttx_ota.bin 537364 51c0b72e186474a629dc4279a3a92d28f3fd574818cd6abea6a753f684d1e4e2",
                "ota_installer_progress.bin 5616 6fd65d296a667e1a7d94ec129adfd26458a4008ef403b331f855192c36eb3e3f",
                "pil_algo_up_demo_nand.dll 504388 e266726fe055ac6ec6f785a9440e8da7421402f2b4d3d7889039ad9b94e119c2",
                "pil_algo_vad_demo.dll 433452 73aefde9d0b7ef83453ba3c6b8491cc6df2393399fdd901ecd6ff5ff85012f61",
                "pil_algo_wakeup_dll_nand.dll 287560 d1594cb8658b228e52c2606d02f1eab696d35a11ed42ddcb725e76a745f5550f",
                "smf.json 23556 43998e7acf06c8f9bc39635655d79120b7061a46f7b23f791f8699536f81836d"
                });

        OtaProfile TMG3_10512 = new OtaProfile(
                "StrixOS-1.0.5.12-TurboIO-TMG3-CANDIDATE.zip", null, "Strix_OS_1.0.5.12",
                NO_DEVICE_EVIDENCE, null, null,
                "TMG3-CANDIDATE-NOT-APPROVED", "Strix OS 1.0.5.12", "TMG3 · Strix OS 1.0.5.12",
                8869710, 7515400, "2e5eff12002191523c35d708f83dbb42422d724e5abd390f74a9416c3788cb93", new String[]{
                "OtaFileInfo.json 2700 19a9f36700350367b76ecaf2c780957404d3f33d0f43bb3e8393b8964f2093f6",
                "bt_controller.bin 625364 0060cc360b04577e8f5ce8f5d54fabde6103a6fef5a1a052260097920165a0c6",
                "cb_fw_venus.bin 114592 8799f12071bdac082218e3601c24ab0989275fc2f7db74e37b8314a225c2cf7d",
                "fac_test_img.bin 1821552 18eb0901c3e0daeae48dd5f015252b6931ea7368f0160c2c985c4e74296d17eb",
                "images.bin 383431 219ba2f7935850a059ac7e6a1ffa181056ce70891501db28238940dfbdc44cc5",
                "lotties.bin 651481 ad66d83a3394034f825a12769aad292fc03e59fa865fe06bc43536b918a0b32b",
                "nuttx_ap.bin 7515400 e05134fe3bfcb961c98db775a4463af09aec95a0dadece256c2441ff7cc60f09",
                "nuttx_apc1.bin 1435740 abee438702d29936a01e60b863f3f3ecdea73097d60c09bcded1a61606098e08",
                "nuttx_audio.bin 1461920 549a72c032595e3829da7d63b7e1fd13cceda1a55dfefa7a7cad02db5a9b42ab",
                "nuttx_bth.bin 1194132 a7c4618ac992170d71fe0951ef6febfa46f13409c0bfc73c06ba74b0a00033f0",
                "ota_installer_progress.bin 5616 6fd65d296a667e1a7d94ec129adfd26458a4008ef403b331f855192c36eb3e3f",
                "pil_algo_up_demo_nand.dll 504388 e266726fe055ac6ec6f785a9440e8da7421402f2b4d3d7889039ad9b94e119c2",
                "pil_algo_vad_demo.dll 433900 5391fd024f1dfd38d031aeff5b1f4e91b13ca6d51f30e67763cd9fdf9db521a8",
                "pil_algo_wakeup_dll_nand.dll 287560 d1594cb8658b228e52c2606d02f1eab696d35a11ed42ddcb725e76a745f5550f",
                "rives.bin 689431 836bc019f7152890b94cafafe2edaa024f317526318349f7833319e41158b104",
                "smf.json 23510 2713dc3a302a65c101fa981500cd8b217766c526b6045bf02db5e9e6763d076d"
                });

        OtaProfile CROWN2_R2_10722 = new OtaProfile(
                        "T10715-CROWN2-R2-1.0.7.22-lab.zip", "T10715-CROWN2-R2-public-ip-exyptigy-lab.zip", "Strix_OS_1.0.7.22",
                        READBACK_10722, DISCOVERY_10722, null,
                        "T10722-CROWN2-R2", "Strix OS 1.0.7.22", "CROWN2-R2 · Strix OS 1.0.7.22",
                        10753875, 9345012, "f33d1bdfba11a43f55d0cdcacf6f6bae029a122086b8e4f5788bf8948c1a30d5", new String[]{
                        "OtaFileInfo.json 3548 0b0353ab71e6381ab29f1b5a15490d9232c00da73279546f1f3cdf22ddd63b49",
                        "amap_rtos_sdk 775556 1765d21ff32beafda370606932193ec23efc68f501acf47bb35333ea39e5185f",
                        "bt_controller.bin 613996 180613fd6999479576e11fe30fba8e40b753c07fe14e641b7b643223cfadcf8b",
                        "cb_fw_venus.bin 114592 8799f12071bdac082218e3601c24ab0989275fc2f7db74e37b8314a225c2cf7d",
                        "com.rayneo.gold_miner.rnp 309312 8877a1822eb9f77435f61858d2b4cbaad2ef7aa49e5438c01d9674460a1761e9",
                        "com.rayneo.mini_block.rnp 217664 9112a6aa879e8c3de59ab75d1556858b4ed6074b4d0098505a0a881a2e0d29cc",
                        "com.rayneo.virtual_pet.rnp 333888 1f6f6e09cfd23d6f7ede4890eb114e16b3a271cd4b478dc61b1b227d74a2623d",
                        "fac_test_img.bin 1 6e340b9cffb37a989ca544e6bb780a2c78901d3fb33738768511a30617afa01d",
                        "images.bin 704781 33824e5d6fb46fca1ab1847d9e946a344d5ae62452f0e4414c46ca0a24a177dd",
                        "lotties.bin 686057 fab3e1e7eb6912fd8dcab12567900813d97528bfcf53c0a7b42ed55557290d4c",
                        "nuttx_ap.bin 9345012 acecff971d08046c5f28f63314c04d549496680ae4e2a1a6550d9eb64c24b526",
                        "nuttx_apc1.bin 1449368 72611c7a617b5e5024dfbacb88cf17971dc1be673fd6baee8fa171adee902706",
                        "nuttx_audio.bin 1461920 549a72c032595e3829da7d63b7e1fd13cceda1a55dfefa7a7cad02db5a9b42ab",
                        "nuttx_bth.bin 1279232 81ef7a3216f91e3e52450c8bf397fda9f1c1d746fe2fddc4e69c8b2935525392",
                        "nuttx_ota.bin 537376 2d5f832f2c7638cdafad9af70d7e265de98f93549a518c73ac9b1a4d2df9d9c9",
                        "ota_installer_progress.bin 5616 6fd65d296a667e1a7d94ec129adfd26458a4008ef403b331f855192c36eb3e3f",
                        "pil_algo_up_demo_nand.dll 513132 8c375d5681c9e69a27306de614372adfd82ba502c0cb7b535261caa40e52bad9",
                        "pil_algo_vad_demo.dll 433452 70c2953731ac06d3461fbde09043c8a3df1c57cefd6e62a740280c47773cb48b",
                        "pil_algo_wakeup_dll_nand.dll 287560 d1594cb8658b228e52c2606d02f1eab696d35a11ed42ddcb725e76a745f5550f",
                        "smf.json 24021 ab7bb134ccda3b1ae9463956feb4f4af0157cee9fc56863787660e47d86301c4"
                        });
        String[] menuPins = CROWN2_R2_10722.pins();
        for (int i = 0; i < menuPins.length; i++) {
            if (menuPins[i].startsWith("OtaFileInfo.json ")) menuPins[i] = "OtaFileInfo.json 3548 955e0e6d5bc7e9c4d23623e25a53e674f28beda16b456768b0d9b1a4c5d6a498";
            if (menuPins[i].startsWith("nuttx_ap.bin ")) menuPins[i] = "nuttx_ap.bin 9345012 88beadabf3a520cc1b6d07ba88122fe214da2fbc43fa7949032a5a9dae9acc95";
        }
        OtaProfile CROWN2_R2_MENU_GEOMETRY = new OtaProfile(
                "T10722-CROWN2-R2-menu-geometry-lab.zip", null, "Strix_OS_1.0.7.22",
                READBACK_10722, DISCOVERY_10722, null,
                "T10722-CROWN2-R2-MENU-GEOMETRY", "Strix OS 1.0.7.22", "CROWN2-R2 · 菜单布局实验",
                10753876, 9345012, "b0809540cc8911e603e2148cc5d384eefbcef4d8dcb468885ef3d95ee6f3353a", menuPins);

        OtaProfile CROWN2_R2_10813 = new OtaProfile(
                        "T10813-CROWN2-R2-lab.zip", null, "Strix_OS_1.0.8.13",
                        READBACK_10813, DISCOVERY_10813, null,
                        "T10813-CROWN2-R2", "Strix OS 1.0.8.13", "CROWN2-R2 · Strix OS 1.0.8.13",
                        11379489, 9465368, "61caa1ba296079c35a6244429dd6bfaacd531b5b3f6767fad451313368bacbf0", new String[]{
                        "OtaFileInfo.json 4982 005fc82eabe6e2ce883efeb0db56f8d844b56e0e84961491cc2dfce6cb170d38",
                        "hifi.bin 1461920 549a72c032595e3829da7d63b7e1fd13cceda1a55dfefa7a7cad02db5a9b42ab",
                        "nand_09850848f765a178aeaed0dc7ecb6e12.dll 287560 d1594cb8658b228e52c2606d02f1eab696d35a11ed42ddcb725e76a745f5550f",
                        "nand_10cdf999907596622ddb53b0a3d4ac23.txt 1 6b86b273ff34fce19d6b804eff5a3f5747ada4eaa22f1d49c01e52ddb7875b4b",
                        "nand_2329a1ef7706aaadeaeeab20e9bea1af.bin 114592 8799f12071bdac082218e3601c24ab0989275fc2f7db74e37b8314a225c2cf7d",
                        "nand_38cca9f1138bbd5a523d1516888e673e.rnp 311360 36904f5d9bc6e56a67651a29581d2d7fe26c2c080d4f64ff0822c1a405291d15",
                        "nand_41a5d806395d34c97b8f6d76ba7a22a7.bin 34872 484993b9c36d3efcdcc4ce673c62e9e4f6b403d62dbaba07ae6a5caec390b552",
                        "nand_4e5ad17dec523bd13d48e0063c7f1781.dll 513132 8c375d5681c9e69a27306de614372adfd82ba502c0cb7b535261caa40e52bad9",
                        "nand_532af0e73048eb5692b1c7397c692b00.bin 1 6e340b9cffb37a989ca544e6bb780a2c78901d3fb33738768511a30617afa01d",
                        "nand_586104c4065c07b45d80331facc56a3a.rnp 903232 6bde225e5a2079fb34f0202688ea4776bb2f327108919f16028e8ff675dbf3e7",
                        "nand_58b5de32ba93fed1b6c38a2813cd905a.bin 480151 2364b4bd4c844f07a498d5b5398c113c7529e9fc04670fceb0cd635b602c299b",
                        "nand_59e1d8e365ac2c29a834876edf9ada62.bin 81988 d0b0e100299f9e88cba571cdc5c8924b4f5530f04d48c8740cf71cd5f2deb578",
                        "nand_997e0f8d64fbc5e465c72dc637f6eb53.rnp 224832 12aa09696b18fdf5c150e7ef2d6a561ab850faf17c06115c1e8912d1d46d2a23",
                        "nand_b27a354ee4ff7e29aff6fdb3bdd0e8ba.bin 5616 6fd65d296a667e1a7d94ec129adfd26458a4008ef403b331f855192c36eb3e3f",
                        "nand_bc9b0d0f8119e868d7ccb239827b31fb.rnp 334400 8fb04667e263610e6bd6184f87fca63ad67de49c1e4a2a40942492f29f0387a0",
                        "nand_cd8b9eebc2fbdafba2d8e12e8441d977 775556 1765d21ff32beafda370606932193ec23efc68f501acf47bb35333ea39e5185f",
                        "nand_d70beb59d2e7da99e89418be2d14f13e.bin 700738 cad37fb96886cdfeffa6ea95e5e2837844e8274efd6870b2ce1995686d4ebf1b",
                        "nand_d7d52b8942f46328550b0da95c9b9ce8.bin 613996 180613fd6999479576e11fe30fba8e40b753c07fe14e641b7b643223cfadcf8b",
                        "nuttx_ap.bin 9465368 2a7183397ee4bdfe016af4e94b5685be27816dab6f6b84e8f24ca989683f363e",
                        "nuttx_apc1.bin 1457120 df00f6751dbb3b9f79fd45c874c0800f6e3cb4650885f55da1af6f67f0878a75",
                        "nuttx_bth.bin 1279712 c05513dc1b7045567ff583f261fcd01acc3d3d86c4534a2a3df55173c9dceed6",
                        "nuttx_ota.bin 544324 ec44994f4fba4a29650aef68bcf3e9b3ca47a75475aa52f6b2b4843406359857",
                        "pil_algo_vad_demo.dll 433452 62501c1ccee2f9987e8e98963835ae131d3604e9b3e8e1f9d443f69084dc1d63",
                        "smf.json 24021 ab7bb134ccda3b1ae9463956feb4f4af0157cee9fc56863787660e47d86301c4"
                        });

        OtaProfile STOCK_10822 = new OtaProfile(
                        "Strix-OS-1.0.8.22-original.zip", null, "Strix_OS_1.0.8.22",
                        READBACK_10822, DISCOVERY_10822, null,
                        "STOCK-10822", "Strix OS 1.0.8.22", "原厂恢复 · Strix OS 1.0.8.22",
                        11501289, 9472576, "329f84036737fbb76c21f9837bb9c01fc550f7ad185039ce97271fc02a1468d5", new String[]{
                        "OtaFileInfo.json 4982 83cfa0fde3c131811039c98b6af407f10d093005a56722cf77c91b166b688360",
                        "hifi.bin 1463608 1b9c27e08ce685ac175432a40d257cf4e8fdffb57e229994a11a9a2b64cd48b5",
                        "nand_09850848f765a178aeaed0dc7ecb6e12.dll 287560 d1594cb8658b228e52c2606d02f1eab696d35a11ed42ddcb725e76a745f5550f",
                        "nand_10cdf999907596622ddb53b0a3d4ac23.txt 1 6b86b273ff34fce19d6b804eff5a3f5747ada4eaa22f1d49c01e52ddb7875b4b",
                        "nand_2329a1ef7706aaadeaeeab20e9bea1af.bin 114592 8799f12071bdac082218e3601c24ab0989275fc2f7db74e37b8314a225c2cf7d",
                        "nand_38cca9f1138bbd5a523d1516888e673e.rnp 345152 1c6762ebac8678179a91d4141980f99483b29663666721b7a77dfbfa1fb9315f",
                        "nand_41a5d806395d34c97b8f6d76ba7a22a7.bin 34872 484993b9c36d3efcdcc4ce673c62e9e4f6b403d62dbaba07ae6a5caec390b552",
                        "nand_4e5ad17dec523bd13d48e0063c7f1781.dll 513132 8c375d5681c9e69a27306de614372adfd82ba502c0cb7b535261caa40e52bad9",
                        "nand_532af0e73048eb5692b1c7397c692b00.bin 1 6e340b9cffb37a989ca544e6bb780a2c78901d3fb33738768511a30617afa01d",
                        "nand_586104c4065c07b45d80331facc56a3a.rnp 917056 603d147fe86fa7ff98f6e88672819004219e0d61e63a0c203712c6885bc91ba3",
                        "nand_58b5de32ba93fed1b6c38a2813cd905a.bin 480151 2364b4bd4c844f07a498d5b5398c113c7529e9fc04670fceb0cd635b602c299b",
                        "nand_59e1d8e365ac2c29a834876edf9ada62.bin 81988 d0b0e100299f9e88cba571cdc5c8924b4f5530f04d48c8740cf71cd5f2deb578",
                        "nand_997e0f8d64fbc5e465c72dc637f6eb53.rnp 259136 44a79cc699801a4efe8ca26f6501b5c812c3ae0219dccddd120451844819e182",
                        "nand_b27a354ee4ff7e29aff6fdb3bdd0e8ba.bin 5616 6fd65d296a667e1a7d94ec129adfd26458a4008ef403b331f855192c36eb3e3f",
                        "nand_bc9b0d0f8119e868d7ccb239827b31fb.rnp 370752 aecd2f89b66fb3abc0c565dc93065b6bfde81fb8af980fdf0a784887f0d60c15",
                        "nand_cd8b9eebc2fbdafba2d8e12e8441d977 775556 1765d21ff32beafda370606932193ec23efc68f501acf47bb35333ea39e5185f",
                        "nand_d70beb59d2e7da99e89418be2d14f13e.bin 700738 cad37fb96886cdfeffa6ea95e5e2837844e8274efd6870b2ce1995686d4ebf1b",
                        "nand_d7d52b8942f46328550b0da95c9b9ce8.bin 613996 180613fd6999479576e11fe30fba8e40b753c07fe14e641b7b643223cfadcf8b",
                        "nuttx_ap.bin 9472576 d386a2853a879bdbe2086f39681e68757720584780d552fb86de8e217b9cd3d4",
                        "nuttx_apc1.bin 1483352 6bd0024a45055e4375a6c0f456ed2f206b7cf3b8f6e079ca7bc3ace14ab64ecd",
                        "nuttx_bth.bin 1335184 12e6c258cfab58b2fe23d6c488a518d9f32fa35a6c88ed1168152560a6ab03d8",
                        "nuttx_ota.bin 544324 f8dfe4a6944adf7a1539592537686572402928744722a65b1369d940d5993da0",
                        "pil_algo_vad_demo.dll 433452 872e5c1d3f6e0b7ec026b05cc59983ee298908efe73541c909d06affb3039bc4",
                        "smf.json 24021 ab7bb134ccda3b1ae9463956feb4f4af0157cee9fc56863787660e47d86301c4"
                });

        return new OtaProfile[]{
                localApVariant("StrixOS-1.0.4.12-TurboPhoto-menu8-EXPERIMENTAL-UNFLASHED.zip", null, "Strix_OS_1.0.4.12", TAP1, "TurboPhoto-R3",
                        9249414, "658352deed03c27102ad4151b104389d7f19a7690c505486d188261a483a32ff",
                        9473376, "dbed42e8ef949ad5b0d327a2382c58a316ec31dff3b2dbbb90e442e695772268",
                        2515, "61e79a3e9b59642501b90841c2685bf554a197bef02a937890ece25694bd167a"),
                localApVariant("StrixOS-1.0.4.12-TurboNavigation-TNV1-EXPERIMENTAL.zip", null, "Strix_OS_1.0.4.12", TAP1, "TNV1",
                        9258094, "e2a76fdcf0d3d07d766a7329d2d93b32350cb8309b73fc9c73726498fafddecb",
                        9487724, "1a0e670cdcdd59d4c987eb72767f37c12e6313e525ddaeab8bed18ae3278d867",
                        2515, "fcc2020d6282c0db21b790d4291e506b3a6e6fcb8a3bbf8ca73d412ca3541df2"),
                localApVariant("StrixOS-1.0.4.12-TurboAnimation-ANIM60-CANDIDATE-NOT-APPROVED.zip", null, "Strix_OS_1.0.4.12", TAP1, "ANIM60",
                        9463311, "46d7fd38fdfcb37804b9d8d549f6e224cbfd7dcf149f9855b5ab8afb4d25e579",
                        9894984, "68c8f2949e6fb17d41b5d71d1221a303c83f0b29b8f5aabd5487cca0da0dc9ad",
                        2515, "45c7bddb04d2bd55b8315653d722478f6b41ccb1f65adcf6ed409276b9332e47"),
                localApVariant("StrixOS-1.0.4.12-TurboMusic-TMU1-EXPERIMENTAL.zip", null, "Strix_OS_1.0.4.12", TAP1, "TMU1-session-fix",
                        9468398, "307a0d41aa76b3ed91a8fcc07b09329d76d78a51584c9954c7896d64b1ad9a81",
                        9902600, "15da0e4ed255587f3b0f2dc422aff9c01d4ea48f3cf71c73407f3fcd6b2c936f",
                        2515, "03767e475ceefd4c3e779d58e85fb2f2b7893485741c8a20197c3754cc855fe7"),
                localApVariant("StrixOS-1.0.4.12-TurboWeRead-TWR1-EXPERIMENTAL.zip", null, "Strix_OS_1.0.4.12", TAP1, "TWR1-WEB03-AP",
                        9291197, "a7a1e98dd22bd45a87bba5f8c19862d5fa3a5f0d5877ed4330cca8face75575c",
                        9544840, "66c88f54c12ad129d8d568261e399350201df47e0ce9904cf8440e03e1f90ab4",
                        2515, "f7577f3027195b6d746b10417f42d055d8aeb7691a88565b7ee73519823466ee"),
                localApVariant("StrixOS-1.0.4.12-TurboFocus-TFP1-FOCUS04-EXPERIMENTAL.zip", null, "Strix_OS_1.0.4.12", TAP1, "TFP1-FOCUS04",
                        9300112, "ad5054e3d7bda90e94d293bea882bd8dd5a125bcc8f42c13a59b2e149313c9e3",
                        9558216, "40b08299d66b08a909c9167400f2f660b17904d6b20026477ac470e860942a24",
                        2515, "21bd0f08234dfdefcad9cea63b8f2ef12cea542a9acc47de1bd832abfc910c24"),
                TAP1,
                localApVariant("StrixOS-1.0.4.12-TurboGlobalRemote-TGR1-CANDIDATE-NOT-APPROVED.zip", null, "Strix_OS_1.0.4.12", TAP1, "TGR1-GLOBAL-01",
                        9322287, "79e56482f4b3688d527ac2ef9c43d7157e6e0767a2d9625aeefe58033808c2ac",
                        9593544, "456929643c3e1bba56d5e4bccaceb62c7290fd3f7f3193161dc043b2bc01e528",
                        2515, "f725f4a4dd09851d551080eb05d200f7a96fac1e8fe3f3d529ba2124d9ad2a29"),
                localApVariant("StrixOS-1.0.4.12-TurboLifeLogCoexist-TLC1-CANDIDATE-NOT-APPROVED.zip", null, "Strix_OS_1.0.4.12", TAP1, "TLC1-01",
                        9322471, "5e2b85acb9cd25e0b245838e665e39d291eae4aae640308f126718eb3185e519",
                        9593736, "bb3fee35ac7ff7f5b76295235323249634cdaf582069972d7b89cff4020f855d",
                        2515, "3cf9c1bcfaa99e15e3cfb93ad8d200a0952a46b8595fdf890a22486207c82344"),
                new OtaProfile(
                        "StrixOS-1.0.5.5-TurboIO-TMIG1-CANDIDATE-NOT-APPROVED.zip", null, "Strix_OS_1.0.5.5",
                        READBACK_10505, DISCOVERY_10505, null,
                        "TMIG1", "Strix OS 1.0.5.5", "TMIG1 · Strix OS 1.0.5.5",
                        8824204, 7373064, "f1d3616cfde5d128a9b60baab420559e38d19300838b0b87ceb1010f2ac5c940", new String[]{
                        "OtaFileInfo.json 2700 ff1fa879bfb219b719cecb1cd56a788fb6ae7693d7f154cc0681e0a7b4f75c9d",
                        "bt_controller.bin 625364 0060cc360b04577e8f5ce8f5d54fabde6103a6fef5a1a052260097920165a0c6",
                        "cb_fw_venus.bin 114592 8799f12071bdac082218e3601c24ab0989275fc2f7db74e37b8314a225c2cf7d",
                        "fac_test_img.bin 1821552 18eb0901c3e0daeae48dd5f015252b6931ea7368f0160c2c985c4e74296d17eb",
                        "images.bin 383431 219ba2f7935850a059ac7e6a1ffa181056ce70891501db28238940dfbdc44cc5",
                        "lotties.bin 651481 ad66d83a3394034f825a12769aad292fc03e59fa865fe06bc43536b918a0b32b",
                        "nuttx_ap.bin 7373064 30522ac7d27a6750274fc2441cf7dd8f3d0ba70d43671e5595b411daa3b135f8",
                        "nuttx_apc1.bin 1423532 40ea15260a56b6c642120b3234a871662d0e74709deab14cda64be0949dacb40",
                        "nuttx_audio.bin 1461920 549a72c032595e3829da7d63b7e1fd13cceda1a55dfefa7a7cad02db5a9b42ab",
                        "nuttx_bth.bin 1189216 d48cb821f30045ea681cae0bfdab766c6d02be6f7b2bd5a75e1c41dc127d1a30",
                        "ota_installer_progress.bin 5616 6fd65d296a667e1a7d94ec129adfd26458a4008ef403b331f855192c36eb3e3f",
                        "pil_algo_up_demo_nand.dll 504388 e266726fe055ac6ec6f785a9440e8da7421402f2b4d3d7889039ad9b94e119c2",
                        "pil_algo_vad_demo.dll 433900 a3253e86dcdcb92a4d0d32fb4a0800da8761138c021a93d1c1dbca51268b66a2",
                        "pil_algo_wakeup_dll_nand.dll 287560 d1594cb8658b228e52c2606d02f1eab696d35a11ed42ddcb725e76a745f5550f",
                        "rives.bin 689431 836bc019f7152890b94cafafe2edaa024f317526318349f7833319e41158b104",
                        "smf.json 23510 2713dc3a302a65c101fa981500cd8b217766c526b6045bf02db5e9e6763d076d"
                        }),
                localApVariant("StrixOS-1.0.5.5-TurboIO-TMG2-CANDIDATE-NOT-APPROVED.zip", null, "Strix_OS_1.0.5.5", TVP2, "TMG2-CANDIDATE-NOT-APPROVED",
                        8842896, "6ae710233feec65e23816f4c89e75584de5f1abdde1f0aa8d74c4a3535ca8473",
                        7408584, "13c1b953ac50b91c87ebbf039b3795eb82e6c47912e7e7d2bfd911f989c14261",
                        2700, "2438f3ad4f7966ff5d1a4b489b8fb931f6410933063b43a8dc092cd4dc5acdae"),
                TVP2,
                TMG3_10512,
                localApVariant("Strix-OS-1.0.5.12-TMG3.zip", null, "Strix_OS_1.0.5.12", TMG3_10512, "TMG3-REPAIRED-127-01",
                        8869710, "adf7a6fa6531c6246e0a067343310ac4c662ddd5b76fbe3aba457a8c4ac68c87",
                        7515400, "20094d589b2453ba97ac764da625e86dcc78b4f76cb00f2a5fd5cba486187f3f",
                        2700, "96c3f7df58e114a71059f088a6b3cb014b501e65f4ca4b0debe35c1d225afe9a"),
                new OtaProfile(
                        "StrixOS-1.0.6.11-TurboIO-TMG3-OFFLINE-CANDIDATE.zip", null, "Strix_OS_1.0.6.11",
                        NO_DEVICE_EVIDENCE, null, null,
                        "TMG3-1.0.6.11", "Strix OS 1.0.6.11", "TMG3 · Strix OS 1.0.6.11 · 离线候选",
                        9570156, 8170888, "c451dce891907de6efbde767f0ab351fd7703f3dff35e76bf0d049d78a643732", new String[]{
                        "OtaFileInfo.json 2886 c23539dc084ceddb3688b5b463e945de16f1ee85452b94002893ad019ef461ae",
                        "amap_rtos_sdk 775548 a14c47776864b5786bf61e4c37e159259c8d7c9b94ad6664e4526eadc445574a",
                        "bt_controller.bin 632384 dd935af210755d94c43995c62d9ec03e469157cd14965b1642c83d2f1daa440b",
                        "cb_fw_venus.bin 114592 8799f12071bdac082218e3601c24ab0989275fc2f7db74e37b8314a225c2cf7d",
                        "fac_test_img.bin 1821552 18eb0901c3e0daeae48dd5f015252b6931ea7368f0160c2c985c4e74296d17eb",
                        "images.bin 390937 404ae1d33592db7592467b24bc29c1c783260fb7cf53f4be22838097f38fa501",
                        "lotties.bin 661305 a8b5fa78e57775a025d90aa94d41245495a555c7ca4399b226b515bc03997162",
                        "nuttx_ap.bin 8170888 f2099b09845ad7e9833a1b27524f844c1e49eeb1868fd09d5072de3247fac0f7",
                        "nuttx_apc1.bin 1442112 c24794d051df5803152fac770051374aff4bd34f6d41ef8ab39853e7b4d05ba9",
                        "nuttx_audio.bin 1461920 549a72c032595e3829da7d63b7e1fd13cceda1a55dfefa7a7cad02db5a9b42ab",
                        "nuttx_bth.bin 1250856 1fd910ea03124cd26d010c3ea3ef6a1b68dc61bd6283dcd07d2ad744d28759ec",
                        "nuttx_ota.bin 536384 016cdd0ba9424512c9669d229b7c81d94eebdb24e15ba3c1c7b461ca32f2bc1a",
                        "ota_installer_progress.bin 5616 6fd65d296a667e1a7d94ec129adfd26458a4008ef403b331f855192c36eb3e3f",
                        "pil_algo_up_demo_nand.dll 504388 e266726fe055ac6ec6f785a9440e8da7421402f2b4d3d7889039ad9b94e119c2",
                        "pil_algo_vad_demo.dll 433900 0153a5a8e6b69ca0b9dd4cc742d45a758351d8209e604f38dbfe046c31f29f01",
                        "pil_algo_wakeup_dll_nand.dll 287560 d1594cb8658b228e52c2606d02f1eab696d35a11ed42ddcb725e76a745f5550f",
                        "smf.json 23556 43998e7acf06c8f9bc39635655d79120b7061a46f7b23f791f8699536f81836d"
                        }),
                localApVariant("TMG4-10611-7af9f2c9.zip", "StrixOS-1.0.6.11-TurboIO-TMG4-OFFLINE-CANDIDATE.zip", "Strix_OS_1.0.6.11", TMG4_10611, "TMG4-10611-7af9f2c9",
                        9538906, "7af9f2c98b183bf5d3d6b1f9eb12b80b696de35f241e348929efd2dc0c8fe536",
                        8125128, "1d2f99221cb0a95d9536d26814544daa0c5f1e29a67bd91721574df0d7d1b6d1",
                        2886, "e185ac83dfbc056031d9b1addc762caedb48cb1a468021e2b7f9eecd9c94087d"),
                TMG4_10611,
                new OtaProfile(
                        "StrixOS-1.0.6.11-TurboIO-TMG4.1-10611-OFFLINE-CANDIDATE.zip", null, "Strix_OS_1.0.6.11",
                        READBACK_10611, DISCOVERY_10611, null,
                        "TMG4.1-10611", "Strix OS 1.0.6.11", "TMG4.1-10611 · Strix OS 1.0.6.11 · 离线候选",
                        9505138, 8073928, "b4110febf1ad290e400abf4c7a431244a8856dbc59d4b089000bd46380749cab", new String[]{
                        "OtaFileInfo.json 2886 4eaec64a29e9932381d21fa2f2d620b25b0e97a1c4e487931ae4f68786c44d92",
                        "amap_rtos_sdk 775548 a14c47776864b5786bf61e4c37e159259c8d7c9b94ad6664e4526eadc445574a",
                        "bt_controller.bin 632384 dd935af210755d94c43995c62d9ec03e469157cd14965b1642c83d2f1daa440b",
                        "cb_fw_venus.bin 114592 8799f12071bdac082218e3601c24ab0989275fc2f7db74e37b8314a225c2cf7d",
                        "fac_test_img.bin 1821552 18eb0901c3e0daeae48dd5f015252b6931ea7368f0160c2c985c4e74296d17eb",
                        "images.bin 390937 404ae1d33592db7592467b24bc29c1c783260fb7cf53f4be22838097f38fa501",
                        "lotties.bin 661305 a8b5fa78e57775a025d90aa94d41245495a555c7ca4399b226b515bc03997162",
                        "nuttx_ap.bin 8073928 e00397506a32df477f6b3d90356a2a7603e5bf3d8d2468c10bee97cac5d1afe8",
                        "nuttx_apc1.bin 1442112 c24794d051df5803152fac770051374aff4bd34f6d41ef8ab39853e7b4d05ba9",
                        "nuttx_audio.bin 1461920 549a72c032595e3829da7d63b7e1fd13cceda1a55dfefa7a7cad02db5a9b42ab",
                        "nuttx_bth.bin 1250856 1fd910ea03124cd26d010c3ea3ef6a1b68dc61bd6283dcd07d2ad744d28759ec",
                        "nuttx_ota.bin 536384 016cdd0ba9424512c9669d229b7c81d94eebdb24e15ba3c1c7b461ca32f2bc1a",
                        "ota_installer_progress.bin 5616 6fd65d296a667e1a7d94ec129adfd26458a4008ef403b331f855192c36eb3e3f",
                        "pil_algo_up_demo_nand.dll 504388 e266726fe055ac6ec6f785a9440e8da7421402f2b4d3d7889039ad9b94e119c2",
                        "pil_algo_vad_demo.dll 433900 0153a5a8e6b69ca0b9dd4cc742d45a758351d8209e604f38dbfe046c31f29f01",
                        "pil_algo_wakeup_dll_nand.dll 287560 d1594cb8658b228e52c2606d02f1eab696d35a11ed42ddcb725e76a745f5550f",
                        "smf.json 23556 43998e7acf06c8f9bc39635655d79120b7061a46f7b23f791f8699536f81836d"
                        }),
                new OtaProfile(
                        "StrixOS-1.0.6.11-TurboIO-TMG4.3-10611-OFFLINE-CANDIDATE.zip", null, "Strix_OS_1.0.6.11",
                        READBACK_10611, DISCOVERY_10611, null,
                        "TMG4.3-10611", "Strix OS 1.0.6.11", "TMG4.3-10611 · Strix OS 1.0.6.11 · 离线候选",
                        9504603, 8073096, "e6dc87a6f948154a8276e1727f154752b3cf6c9120ee945a4bf1963bfb25d708", new String[]{
                        "OtaFileInfo.json 2886 997f01ad950d957fc945a0c37c5a25b4fc42096e11b638fbffad70845f0f179f",
                        "amap_rtos_sdk 775548 a14c47776864b5786bf61e4c37e159259c8d7c9b94ad6664e4526eadc445574a",
                        "bt_controller.bin 632384 dd935af210755d94c43995c62d9ec03e469157cd14965b1642c83d2f1daa440b",
                        "cb_fw_venus.bin 114592 8799f12071bdac082218e3601c24ab0989275fc2f7db74e37b8314a225c2cf7d",
                        "fac_test_img.bin 1821552 18eb0901c3e0daeae48dd5f015252b6931ea7368f0160c2c985c4e74296d17eb",
                        "images.bin 390937 404ae1d33592db7592467b24bc29c1c783260fb7cf53f4be22838097f38fa501",
                        "lotties.bin 661305 a8b5fa78e57775a025d90aa94d41245495a555c7ca4399b226b515bc03997162",
                        "nuttx_ap.bin 8073096 6531f91553ca33c1ee276a492c23f1b0a3957fe3e627eb0189bd68b3b457b50e",
                        "nuttx_apc1.bin 1442112 c24794d051df5803152fac770051374aff4bd34f6d41ef8ab39853e7b4d05ba9",
                        "nuttx_audio.bin 1461920 549a72c032595e3829da7d63b7e1fd13cceda1a55dfefa7a7cad02db5a9b42ab",
                        "nuttx_bth.bin 1250856 1fd910ea03124cd26d010c3ea3ef6a1b68dc61bd6283dcd07d2ad744d28759ec",
                        "nuttx_ota.bin 536384 016cdd0ba9424512c9669d229b7c81d94eebdb24e15ba3c1c7b461ca32f2bc1a",
                        "ota_installer_progress.bin 5616 6fd65d296a667e1a7d94ec129adfd26458a4008ef403b331f855192c36eb3e3f",
                        "pil_algo_up_demo_nand.dll 504388 e266726fe055ac6ec6f785a9440e8da7421402f2b4d3d7889039ad9b94e119c2",
                        "pil_algo_vad_demo.dll 433900 0153a5a8e6b69ca0b9dd4cc742d45a758351d8209e604f38dbfe046c31f29f01",
                        "pil_algo_wakeup_dll_nand.dll 287560 d1594cb8658b228e52c2606d02f1eab696d35a11ed42ddcb725e76a745f5550f",
                        "smf.json 23556 43998e7acf06c8f9bc39635655d79120b7061a46f7b23f791f8699536f81836d"
                        }),
                new OtaProfile(
                        "TMG5-10611.zip", null, "Strix_OS_1.0.6.11",
                        READBACK_10611, DISCOVERY_10611, null,
                        "TMG5-10611", "Strix OS 1.0.6.11", "TMG5-10611 · Strix OS 1.0.6.11 · widgets_v2 离线候选",
                        9508740, 8077640, "805ce6238e883c5af3d05b97e5e2e7cd3d7d472ee638534dbbf9e346c3d42269", new String[]{
                        "OtaFileInfo.json 2886 646c051d88a6c8292c66ad4d3ee3657d204d0eb8e3290fcdda502826971b361c",
                        "amap_rtos_sdk 775548 a14c47776864b5786bf61e4c37e159259c8d7c9b94ad6664e4526eadc445574a",
                        "bt_controller.bin 632384 dd935af210755d94c43995c62d9ec03e469157cd14965b1642c83d2f1daa440b",
                        "cb_fw_venus.bin 114592 8799f12071bdac082218e3601c24ab0989275fc2f7db74e37b8314a225c2cf7d",
                        "fac_test_img.bin 1821552 18eb0901c3e0daeae48dd5f015252b6931ea7368f0160c2c985c4e74296d17eb",
                        "images.bin 390937 404ae1d33592db7592467b24bc29c1c783260fb7cf53f4be22838097f38fa501",
                        "lotties.bin 661305 a8b5fa78e57775a025d90aa94d41245495a555c7ca4399b226b515bc03997162",
                        "nuttx_ap.bin 8077640 68d062e598652e1e685d695309ab1ac7b0a2e56b63cd07e5023934e06acaaa32",
                        "nuttx_apc1.bin 1442112 c24794d051df5803152fac770051374aff4bd34f6d41ef8ab39853e7b4d05ba9",
                        "nuttx_audio.bin 1461920 549a72c032595e3829da7d63b7e1fd13cceda1a55dfefa7a7cad02db5a9b42ab",
                        "nuttx_bth.bin 1250856 1fd910ea03124cd26d010c3ea3ef6a1b68dc61bd6283dcd07d2ad744d28759ec",
                        "nuttx_ota.bin 536384 016cdd0ba9424512c9669d229b7c81d94eebdb24e15ba3c1c7b461ca32f2bc1a",
                        "ota_installer_progress.bin 5616 6fd65d296a667e1a7d94ec129adfd26458a4008ef403b331f855192c36eb3e3f",
                        "pil_algo_up_demo_nand.dll 504388 e266726fe055ac6ec6f785a9440e8da7421402f2b4d3d7889039ad9b94e119c2",
                        "pil_algo_vad_demo.dll 433900 0153a5a8e6b69ca0b9dd4cc742d45a758351d8209e604f38dbfe046c31f29f01",
                        "pil_algo_wakeup_dll_nand.dll 287560 d1594cb8658b228e52c2606d02f1eab696d35a11ed42ddcb725e76a745f5550f",
                        "smf.json 23556 43998e7acf06c8f9bc39635655d79120b7061a46f7b23f791f8699536f81836d"
                        }),
                localApVariant("TMIG2-VIDEO-R1-1.0.6.11-lab.zip", null, "Strix_OS_1.0.6.11", TMG4_10611, "TMIG2-VIDEO-R1",
                        9589819, "c03321061605aba186b44e7b90d86d3b13a2f75e081687fc684680e2800a4e8a",
                        8196152, "066f43d76dee15ee9c267903982eaddd3f0835066e03ea43827f84d7e764cf5f",
                        2886, "eb8718a5bea071fa74b0a6f64cf216dad70236b0600ed82ffe5989e7e7347ae3"),
                CROWN2_10715,
                localApVariant("T10715-CROWN2-MENU-FINAL.zip", "T10715-CROWN2-1.0.7.15-lab.zip", "Strix_OS_1.0.7.15", CROWN2_10715, "T10715-CROWN2-MENU-FINAL",
                        10670233, "abb200c069dddd67ed1871c1aa46f7eb2c88624871da654bc2d98c0e3d3f2ad3",
                        9397704, "5b7a6e6eaef571e61a30c62b602568ef32cc6bae31dc7ae095af0e0e61dcd1a8",
                        3554, "70b4d5ede2a6312ca2780318e3ee93bfbe02a090eb5484c9045d571324a14399"),
                new OtaProfile(
                        "T10715-CROWN2-R2-1.0.7.15-lab.zip", null, "Strix_OS_1.0.7.15",
                        READBACK_10715, null, null,
                        "T10715-CROWN2-R2", "Strix OS 1.0.7.15", "CROWN2-R2 · Strix OS 1.0.7.15",
                        10597791, 9278316, "b216adba37644a7ee952a3ffea412781a4557cafe872d665c74bd970465e5d88", new String[]{
                        "OtaFileInfo.json 3554 d1c3ff19df3bf1352b838b194dd2b2f58c3de4ebeb0b4b7c33769139ed377781",
                        "amap_rtos_sdk 775548 a14c47776864b5786bf61e4c37e159259c8d7c9b94ad6664e4526eadc445574a",
                        "bt_controller.bin 613996 180613fd6999479576e11fe30fba8e40b753c07fe14e641b7b643223cfadcf8b",
                        "cb_fw_venus.bin 114592 8799f12071bdac082218e3601c24ab0989275fc2f7db74e37b8314a225c2cf7d",
                        "com.rayneo.gold_miner.rnp 261696 a3d9eaad28b2685f2b8a5a1e61eb815ac51e322fcd8692ef08df30ebf75087c7",
                        "com.rayneo.mini_block.rnp 175680 90ac95306e95fad36a7e102db5c34203f1dc871689db24bf546ba8a3f5f269a2",
                        "com.rayneo.virtual_pet.rnp 284224 e882ff9ae73380f92723cc918a1af0ed3e398e0332b7c0ece612f8be63567e8b",
                        "fac_test_img.bin 1821552 18eb0901c3e0daeae48dd5f015252b6931ea7368f0160c2c985c4e74296d17eb",
                        "images.bin 450307 7dbcdb1ea6d299e22d162b83090425490cdbf5539334faefbbc3055bbd0cf820",
                        "lotties.bin 757200 1a8df3b76a77d306f77e323b539f8531d99a52173634bacedca5c0e497b6b537",
                        "nuttx_ap.bin 9278316 0e2608f84b4df7435e7379d97ae01d4e6b6208a80799513b68b5394fb21febdf",
                        "nuttx_apc1.bin 1443144 9ab171cfffeaaa1a3f2bbad1e754cfaf62b78778e3ae94283426e1b7a80d7184",
                        "nuttx_audio.bin 1461920 549a72c032595e3829da7d63b7e1fd13cceda1a55dfefa7a7cad02db5a9b42ab",
                        "nuttx_bth.bin 1279220 854278b7808d7b3f76147ea29e23b0d92186fb81e427590a916ca312f63c697b",
                        "nuttx_ota.bin 537364 51c0b72e186474a629dc4279a3a92d28f3fd574818cd6abea6a753f684d1e4e2",
                        "ota_installer_progress.bin 5616 6fd65d296a667e1a7d94ec129adfd26458a4008ef403b331f855192c36eb3e3f",
                        "pil_algo_up_demo_nand.dll 504388 e266726fe055ac6ec6f785a9440e8da7421402f2b4d3d7889039ad9b94e119c2",
                        "pil_algo_vad_demo.dll 433452 73aefde9d0b7ef83453ba3c6b8491cc6df2393399fdd901ecd6ff5ff85012f61",
                        "pil_algo_wakeup_dll_nand.dll 287560 d1594cb8658b228e52c2606d02f1eab696d35a11ed42ddcb725e76a745f5550f",
                        "smf.json 23556 43998e7acf06c8f9bc39635655d79120b7061a46f7b23f791f8699536f81836d"
                        }),
                CROWN2_R2_10722,
                CROWN2_R2_MENU_GEOMETRY,
                CROWN2_R2_10813,
                STOCK_10822,
                // Offline only. No discovery or device authorization for this candidate.
                localApVariant("T10822-CROWN2-R2-lab.zip", null, STOCK_10822.directory, STOCK_10822, "T10822-CROWN2-R2",
                        11536490, "bf7b05e44c0b15589e4cee060c933282a7471780ea4d49fed391a1b44eb42592",
                        9556184, "663e398c5ec8a2255e92d8ebe1253cb909830281be35a2a5cb12f4889832b37a",
                        4982, "42117e849d6e6117b0d7898b90931b3c0fe9ed633352ddaf01cb118f2296a47f"),
                new OtaProfile(
                        "Strix-OS-public-ip-gqeiolgn-original-10813.zip", null, "Strix_OS_1.0.8.13",
                        READBACK_10813, DISCOVERY_10813, null,
                        "STOCK-10813", "Strix OS 1.0.8.13", "原厂恢复 · Strix OS 1.0.8.13",
                        11344686, 9381736, "a5ec3bfdae446fdb7bdcdae1c1def7e13c3b76e903258297c02e8510741dccce", new String[]{
                        "OtaFileInfo.json 4982 f73e6179f25da9a05c03f54f8af1ffe624be4b67b208dfb141f6b58c6e0ad612",
                        "hifi.bin 1461920 549a72c032595e3829da7d63b7e1fd13cceda1a55dfefa7a7cad02db5a9b42ab",
                        "nand_09850848f765a178aeaed0dc7ecb6e12.dll 287560 d1594cb8658b228e52c2606d02f1eab696d35a11ed42ddcb725e76a745f5550f",
                        "nand_10cdf999907596622ddb53b0a3d4ac23.txt 1 6b86b273ff34fce19d6b804eff5a3f5747ada4eaa22f1d49c01e52ddb7875b4b",
                        "nand_2329a1ef7706aaadeaeeab20e9bea1af.bin 114592 8799f12071bdac082218e3601c24ab0989275fc2f7db74e37b8314a225c2cf7d",
                        "nand_38cca9f1138bbd5a523d1516888e673e.rnp 311360 36904f5d9bc6e56a67651a29581d2d7fe26c2c080d4f64ff0822c1a405291d15",
                        "nand_41a5d806395d34c97b8f6d76ba7a22a7.bin 34872 484993b9c36d3efcdcc4ce673c62e9e4f6b403d62dbaba07ae6a5caec390b552",
                        "nand_4e5ad17dec523bd13d48e0063c7f1781.dll 513132 8c375d5681c9e69a27306de614372adfd82ba502c0cb7b535261caa40e52bad9",
                        "nand_532af0e73048eb5692b1c7397c692b00.bin 1 6e340b9cffb37a989ca544e6bb780a2c78901d3fb33738768511a30617afa01d",
                        "nand_586104c4065c07b45d80331facc56a3a.rnp 903232 6bde225e5a2079fb34f0202688ea4776bb2f327108919f16028e8ff675dbf3e7",
                        "nand_58b5de32ba93fed1b6c38a2813cd905a.bin 480151 2364b4bd4c844f07a498d5b5398c113c7529e9fc04670fceb0cd635b602c299b",
                        "nand_59e1d8e365ac2c29a834876edf9ada62.bin 81988 d0b0e100299f9e88cba571cdc5c8924b4f5530f04d48c8740cf71cd5f2deb578",
                        "nand_997e0f8d64fbc5e465c72dc637f6eb53.rnp 224832 12aa09696b18fdf5c150e7ef2d6a561ab850faf17c06115c1e8912d1d46d2a23",
                        "nand_b27a354ee4ff7e29aff6fdb3bdd0e8ba.bin 5616 6fd65d296a667e1a7d94ec129adfd26458a4008ef403b331f855192c36eb3e3f",
                        "nand_bc9b0d0f8119e868d7ccb239827b31fb.rnp 334400 8fb04667e263610e6bd6184f87fca63ad67de49c1e4a2a40942492f29f0387a0",
                        "nand_cd8b9eebc2fbdafba2d8e12e8441d977 775556 1765d21ff32beafda370606932193ec23efc68f501acf47bb35333ea39e5185f",
                        "nand_d70beb59d2e7da99e89418be2d14f13e.bin 700738 cad37fb96886cdfeffa6ea95e5e2837844e8274efd6870b2ce1995686d4ebf1b",
                        "nand_d7d52b8942f46328550b0da95c9b9ce8.bin 613996 180613fd6999479576e11fe30fba8e40b753c07fe14e641b7b643223cfadcf8b",
                        "nuttx_ap.bin 9381736 3715502086e5f3289497989ae5242dca63d0195ca6438b86054415a30a303ea2",
                        "nuttx_apc1.bin 1457120 df00f6751dbb3b9f79fd45c874c0800f6e3cb4650885f55da1af6f67f0878a75",
                        "nuttx_bth.bin 1279712 c05513dc1b7045567ff583f261fcd01acc3d3d86c4534a2a3df55173c9dceed6",
                        "nuttx_ota.bin 544324 ec44994f4fba4a29650aef68bcf3e9b3ca47a75475aa52f6b2b4843406359857",
                        "pil_algo_vad_demo.dll 433452 62501c1ccee2f9987e8e98963835ae131d3604e9b3e8e1f9d443f69084dc1d63",
                        "smf.json 24021 ab7bb134ccda3b1ae9463956feb4f4af0157cee9fc56863787660e47d86301c4"
                        }),
                new OtaProfile(
                        null, null, "Strix_OS_1.0.6.11",
                        NO_DEVICE_EVIDENCE, null, null,
                        "STOCK-1.0.6.11", "Strix OS 1.0.6.11", "Strix OS 1.0.6.11 · 原厂对照",
                        9472935, 7967244, "e403d73b84c20277f183788d778beb7a0ad8336af27efb112c66b7169fcaa320", new String[]{
                        "OtaFileInfo.json 2901 c5c09444e28bde6d13c9916aca17dd78b19e676854be4991b260e134d55f91a9",
                        "amap_rtos_sdk 775548 a14c47776864b5786bf61e4c37e159259c8d7c9b94ad6664e4526eadc445574a",
                        "bt_controller.bin 632384 dd935af210755d94c43995c62d9ec03e469157cd14965b1642c83d2f1daa440b",
                        "cb_fw_venus.bin 114592 8799f12071bdac082218e3601c24ab0989275fc2f7db74e37b8314a225c2cf7d",
                        "fac_test_img.bin 1821552 18eb0901c3e0daeae48dd5f015252b6931ea7368f0160c2c985c4e74296d17eb",
                        "images.bin 390937 404ae1d33592db7592467b24bc29c1c783260fb7cf53f4be22838097f38fa501",
                        "lotties.bin 661305 a8b5fa78e57775a025d90aa94d41245495a555c7ca4399b226b515bc03997162",
                        "nuttx_ap.bin 7967244 9bbf7be31ebb7f8600e6ea4bf51831a151e2af6d4eb8e6ccfcf55d67f2e71260",
                        "nuttx_apc1.bin 1442112 c24794d051df5803152fac770051374aff4bd34f6d41ef8ab39853e7b4d05ba9",
                        "nuttx_audio.bin 1461920 549a72c032595e3829da7d63b7e1fd13cceda1a55dfefa7a7cad02db5a9b42ab",
                        "nuttx_bth.bin 1250856 1fd910ea03124cd26d010c3ea3ef6a1b68dc61bd6283dcd07d2ad744d28759ec",
                        "nuttx_ota.bin 536384 016cdd0ba9424512c9669d229b7c81d94eebdb24e15ba3c1c7b461ca32f2bc1a",
                        "ota_installer_progress.bin 5616 6fd65d296a667e1a7d94ec129adfd26458a4008ef403b331f855192c36eb3e3f",
                        "pil_algo_up_demo_nand.dll 504388 e266726fe055ac6ec6f785a9440e8da7421402f2b4d3d7889039ad9b94e119c2",
                        "pil_algo_vad_demo.dll 433900 0153a5a8e6b69ca0b9dd4cc742d45a758351d8209e604f38dbfe046c31f29f01",
                        "pil_algo_wakeup_dll_nand.dll 287560 d1594cb8658b228e52c2606d02f1eab696d35a11ed42ddcb725e76a745f5550f",
                        "smf.json 23556 43998e7acf06c8f9bc39635655d79120b7061a46f7b23f791f8699536f81836d"
                        }),
        };
    }

    private static OtaProfile localApVariant(String file, String alias, String directory, OtaProfile base, String token,
                                            int zipBytes, String zipSha, int apBytes, String apSha,
                                            int manifestBytes, String manifestSha) {
        String[] pins = base.pins();
        for (int i = 0; i < pins.length; i++) {
            if (pins[i].startsWith("nuttx_ap.bin ")) pins[i] = "nuttx_ap.bin " + apBytes + " " + apSha;
            if (pins[i].startsWith("OtaFileInfo.json ")) pins[i] = "OtaFileInfo.json " + manifestBytes + " " + manifestSha;
        }
        return new OtaProfile(file, alias, directory, NO_DEVICE_EVIDENCE, null, null, token,
                base.version, token + " · " + base.version, zipBytes, apBytes, zipSha, pins);
    }

    private OtaFirmwareCatalog() {}
}
