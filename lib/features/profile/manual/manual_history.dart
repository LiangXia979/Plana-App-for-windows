// One-time bridge for the pre-baseline Windows 69–73 packaged manuals.
// Keys are page/heading/block type, or page/field/field for page text.
// Values are pairs of old and replacement SHA-256 prefixes (UTF-8, 24 hex).
// Only known published text is included. Future saves record manualBase.
const publishedManualChanges = <String, Map<String, String>>{
  'assistant-entry/feature-map/p': {
    '62504dc955fd5053a286de9a': '38b1ba858f79ccde34fc3fbc',
  },
  'release-notes/local-changes/ul': {
    '00a4b894ebe1767c652c937a': 'fee64856a36c0866864457e3',
    '3492237dd699485e666f76b2': 'fee64856a36c0866864457e3',
    '9a67faf3dd18dadc683e59b6': 'fee64856a36c0866864457e3',
    '8b185d2be4cc7492ceb8dc94': '84c27b21ef965dcfe0befd7e',
    'f3c136b00e49111a1607e7e0': '84c27b21ef965dcfe0befd7e',
    'a5591e0656704ed1269e59cf': '84c27b21ef965dcfe0befd7e',
  },
  'workshop-stars/star-budget/p': {
    'ce8a3fbf93d8df00794f5b99': 'f732df6dc80b5f0d738f28ce',
  },
  'assistant-entry/reply-feedback/p': {
    '7e777839516f7f4613103724': '572dfdf9ab8c5349402b61f1',
  },
  'appearance-topbar/star-animation/p': {
    'b16e20f72d905071fe4cf1f7': '9e0c49fef1091e379a9148fe',
  },
  'appearance-topbar/summary/summary': {
    'c6ee7b2772dffeb33ba4a28b': '0abd86cc5dd5eeb0c1497601',
  },
  'appearance-topbar/topbar-switches-detail/ul': {
    '6797b2791f469cd6e874da1b': '46f3c23ad260be31399b3e34',
  },
  'assistant-endpoints/add-endpoint/p': {
    '9a44e18b447b466dc5738a6c': 'a54e1fc4ad1542f1b6b96234',
  },
  'assistant-endpoints/summary/summary': {
    '4e9716ea8ac7b8ad299e4dac': '5840771c3e753f280ca4b7f5',
  },
  'assistant-entry/app-help-mode/ul': {
    'f94e7b942da0110594409aba': 'd11d6cb7995be19b9e6c8456',
  },
  'assistant-entry/app-help-mode/p': {
    '1e61d61b582c4c1d9041f920': '936134066f7193571043f512',
    '0a1f2e8ceeff8939b35c4692': '936134066f7193571043f512',
  },
  'assistant-entry/local-app-help/p': {
    '31c343dacd5559664700a4ee': 'fe54d8b9acdaa949607ec1d2',
    '56351d161409e41a6e48bcc5': 'fe54d8b9acdaa949607ec1d2',
    '23566174ddb1a870ec6ea650': 'fe54d8b9acdaa949607ec1d2',
    'f006c0ec3a98d160343ab40d': 'fe54d8b9acdaa949607ec1d2',
    '36a26f0f1421e7cc6511a297': 'fe54d8b9acdaa949607ec1d2',
    '3c03e0113bd4595857960a5e': 'fe54d8b9acdaa949607ec1d2',
  },
  'assistant-entry/summary/summary': {
    'a1c3d4e4e02d92d159c973c8': 'c672eb173a4418fe80a9c1d9',
  },
  'assistant-presets/preset-versions/p': {
    '848ee871f3f4ffd523627e23': '44a61e6311168a2d7f05d69e',
  },
  'assistant-subscriptions/antigravity-signin/ol': {
    '0ac30c2a6ec56ed40ada1dfc': 'a21eafcf67936b5e60ad8aa4',
    'c860e239291edacc80a2ec20': 'a21eafcf67936b5e60ad8aa4',
    '78b3518f89fc4e289d28a6c3': 'a21eafcf67936b5e60ad8aa4',
    'dcebfd8d8f49ab8bb0e14463': 'a21eafcf67936b5e60ad8aa4',
    'c233b3508e322f83d5aa6ce3': '4d34c8b7d62836d468707db3',
    '7be238a09959cc77e5b2c449': 'a21eafcf67936b5e60ad8aa4',
  },
  'assistant-subscriptions/antigravity-signin/p': {
    'd032299cabe51905a07fa6cf': 'f2762b7fe30ed7d3d77b4c51',
    '3fbdd12d1e8d3fdce9adfbfe': 'f2762b7fe30ed7d3d77b4c51',
    '3a7641922937e9bc75123d43': 'f2762b7fe30ed7d3d77b4c51',
    '234fa74131e8047816f96ba3': 'f2762b7fe30ed7d3d77b4c51',
    '4a6c51f425cecfb5580e2c96': 'f2762b7fe30ed7d3d77b4c51',
    '921c4348c57af1a695570402': 'f2762b7fe30ed7d3d77b4c51',
    '6f0d4aeb37e95936ae3f40d5': 'f2762b7fe30ed7d3d77b4c51',
  },
  'assistant-subscriptions/summary/summary': {
    '6b7be4f9293f978ccab533de': '32fae1bafa7d56ad555bd4a2',
  },
  'backup-storage/storage-stats/p': {
    '44a4d50fed4514a2d004fe33': 'e0870891d49e1de5c010c390',
  },
  'canvas-params/multi-canvas/p': {
    '7e6459248bfe97ce2708ff62': 'cd4969bcb04724035c6d8b05',
  },
  'canvas-params/size-and-import/p': {
    '2df21484fc91076cf6ad0ac9': 'fa3e58bbd9c276edeb89abe9',
    '885ae8f0132350c81065b867': 'fa3e58bbd9c276edeb89abe9',
  },
  'codex-browse/codex-layout/p': {
    '1e53196367e44f0701bc62ee': '9a32af8e6408dc1254963018',
  },
  'edit-manual/insert-media/p': {
    '8d3ca027d507e1078f16e021': '1cf0cb6d85adb432da4a3e0b',
  },
  'edit-manual/summary/summary': {
    '3c253ee6d09371eaa44cd996': 'c06c17e53f4132b2933c9210',
  },
  'external-libraries/browse-forms/ul': {
    '2986990931a952aa9904458a': '4c09ce6c6b1cdc9adf452ce5',
  },
  'external-libraries/connect-source/ol': {
    '55fbdbfb99301c605e2e8eef': 'c11d5b1d60cc90de8bb72fab',
    '6b885cd0b22ef627e84a4ed4': 'c11d5b1d60cc90de8bb72fab',
    '8ffe3a9b6bc90590b81d8678': '40422aaa1150d75a7f60a3a9',
  },
  'first-setup/desktop-guide/ol': {
    '71f4a96a68372a42373722e9': 'c0d485de03c982aa61bfb423',
  },
  'first-setup/summary/summary': {
    '6e54295675af099059e24a5b': 'f6a9d8899204cffc5865dac0',
  },
  'gallery-detail/refill-canvas/p': {
    '4a979f42c6aca961a503aa66': 'b381079c309bf75d54cb805c',
  },
  'gallery-export/summary/summary': {
    '3b879af053bc9cef12273fc2': 'b523c94bd5d563e154d98214',
  },
  'gallery-overview/drag-reorder/ul': {
    '0064b14bae859bc8b32f1719': '7ca59a4fa8d43dddb694ac9d',
    'c344eea1f6e01794cbb2d133': '5874aa3df198d2c57a16c565',
  },
  'gallery-overview/fixed-vs-custom/p': {
    '45506059a66bfc8064f240e3': '2fd4faaf2f88524d9de3517d',
  },
  'gallery-overview/search-date-filter/p': {
    '43e58205d614e1d7786c44c2': 'e196e820078eda36828a8ddc',
  },
  'gallery-overview/summary/summary': {
    '273abad16cc45bf250cf092d': '3c2f4ea618c2acceb315be0e',
  },
  'gallery-trash/trash-retention/p': {
    '4ec00c1088fcc50185dcc0f5': 'f1c9fb3cf8cefe19ba91078d',
    '8852148ab93b78a2ad085eb6': '8bc5b8c5bdfcae1437304d69',
  },
  'gen-presets/prompt-preset-mgr/p': {
    '617d46219e4be94ddabe53af': '451f8a208b797d40bc2f2681',
    '723e3df22f917edc24669743': '33bfd64c19fd480d3643c696',
  },
  'gen-presets/summary/summary': {
    '20728c2ff051929cb6c71fb3': 'cbc33b3ccad1d2fe5203cbb0',
  },
  'image-compare/summary/summary': {
    '53434797c837b3dd90032446': '40012d57a1113ace3a12fe46',
  },
  'image-metadata/export-templates/ol': {
    '739f72fc14c0b5e9b31427ec': 'a4a75e0d4f1d6b3b0d4fbd32',
  },
  'image-metadata/summary/summary': {
    'e4e6c0b1393c2abbc346b12a': '92ee3ca0b0bd63db311ae321',
  },
  'inpaint-director/inpaint-flow/p': {
    'fe3e6d72662c9708b12940ee': '742562fecc138299dc0c606c',
  },
  'inspiration-filters/public-blocklist/ol': {
    '64cd445f24c99f3a734a5534': '4f574793135d32041997555a',
  },
  'inspiration-filters/tag-matching/ul': {
    'bca4069157fd330fdbc5a526': '01738b8fd72d1dd0acb4c3e8',
  },
  'layout-switches/summary/summary': {
    '1f1249f6480293b24d1ae911': '9022fed68896511b2a9765a4',
  },
  'network-proxy/local-proxy/p': {
    '33a9ed31c976ee39e3868b3b': '00e7d26551bb39628729ca79',
  },
  'network-proxy/route-diagnostic/p': {
    'bbdc39a8e40138c5fff673bc': 'd2d97e16a593808b11a5f820',
  },
  'prompt-blocks/chip-anatomy/p': {
    '81e24d8099a692c392eb843b': '147ccd4bd18f517b48abcb19',
  },
  'prompt-blocks/summary/summary': {
    '21f0686b44783055057df966': 'd613cc9252a70c67f2bc527f',
  },
  'prompt-workbench/complete-and-insert/p': {
    '1a46a8422226d03c3fea2e67': 'a5218b1c1bd4e1fcb7799c42',
    '2ff7dc58a1e315c21616a162': 'd1a6e700f55aa273a335e329',
  },
  'prompt-workbench/summary/summary': {
    '0dac16f27c3a6f5d78db2ff5': '41b09efad03513461674afd0',
  },
  'shortcuts/summary/summary': {
    '8f7fd60a411784f0893da301': '1fcf9f8842f4a5cf491a2463',
  },
  'temporary-gallery/choose-pool/p': {
    'fdeb3af3395fccdf2cdfa593': '350d071a36b0b0727a594876',
  },
  'troubleshooting/diagnostic-logs/p': {
    '22381c541c924a8b58011553': '0941ad0172cc88d20b50fd8e',
  },
  'weight-converter/summary/summary': {
    '59cb2591c17bfeba2b4d2758': 'b0e86f88c3a5ebf2fa6fc3b0',
  },
  'welcome/core-workspaces/p': {
    'ac21492d187169884ed9100a': 'a15a13a47c0cd11772dcac34',
  },
  'welcome/prepare-account/p': {
    'b13e7e4ab290fe9c5b0f1618': '8cde4c83e4e526c4ba843a15',
  },
  'workshop-manual/summary/summary': {
    '0841ad5cc4002feb0e30f19f': 'a5acd8ac8d7f59129a3dd2dd',
  },
  'workshop-stars/choose/ol': {
    '7e5bd10d27b03c7d6d65e32d': 'c64cf5fc1a6363102d08c908',
  },
  'workshop-stars/star-wait/p': {
    '3e8696ef4cf50548326a822c': 'b46a62a4a6e7e19569b5145d',
  },
  'workshop-stars/summary/summary': {
    '066aa902c311137e31d2f48b': '08ac54e670b9304ee8bb4806',
    'b5b851fe6d7fe63f3a628e33': '08ac54e670b9304ee8bb4806',
  },
  'workshop-start/setup/ol': {
    '1764f96b7756f73637c47092': 'b9250c713ef5f1b7150577df',
  },
};
