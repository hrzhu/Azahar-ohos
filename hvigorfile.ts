import { appTasks, OhosAppContext, OhosPluginId } from '@ohos/hvigor-ohos-plugin';
import { getNode, hvigor } from '@ohos/hvigor';
import * as fs from 'fs';
import * as path from 'path';

interface SigningConfigItem {
  name: string;
  type?: string;
  material?: Record<string, string>;
}

interface ProductItem {
  name: string;
  signingConfig?: string;
}

const rootNode = getNode(__filename);

rootNode.afterNodeEvaluate((node) => {
  const appContext = node.getContext(OhosPluginId.OHOS_APP_PLUGIN) as OhosAppContext | undefined;
  if (!appContext || typeof appContext.getBuildProfileOpt !== 'function') {
    return;
  }

  const buildProfileOpt = appContext.getBuildProfileOpt();
  if (!buildProfileOpt?.app) {
    return;
  }

  // Optional local gitignored signing configs: <projectRoot>/signing/signing-configs.json
  // Format: { "signingConfigs": [ { "name": "default", ... }, { "name": "debug", ... } ] }
  const localSigningPath = path.join(node.getNodePath(), 'signing', 'signing-configs.json');
  if (fs.existsSync(localSigningPath)) {
    try {
      const raw = JSON.parse(fs.readFileSync(localSigningPath, 'utf-8')) as {
        signingConfigs?: SigningConfigItem[];
      };
      if (Array.isArray(raw.signingConfigs) && raw.signingConfigs.length > 0) {
        buildProfileOpt.app.signingConfigs = raw.signingConfigs;
      }
    } catch (err) {
      console.warn(`[hvigorfile] Failed to parse ${localSigningPath}: ${String(err)}`);
    }
  }

  // Explicit override: `-p signing=default|debug` or env `OHOS_SIGNING_CONFIG`
  const extSigning = hvigor.getParameter().getExtParam('signing');
  const explicitSigning = (typeof extSigning === 'string' && extSigning.length > 0)
    ? extSigning
    : (process.env.OHOS_SIGNING_CONFIG ?? '');

  // Auto-selection:
  // - Building `.app` for store release (`assembleApp`) -> "default" (release signing key)
  // - Local HAP run/test (`assembleHap`, even with `buildMode=release` for full C++ speed) -> "debug"
  const isAppPackageBuild = process.argv.some((arg) => /assembleApp/i.test(arg));
  const targetSigning: string = explicitSigning.length > 0
    ? explicitSigning
    : (isAppPackageBuild ? 'default' : 'debug');

  const products = (buildProfileOpt.app.products ?? []) as ProductItem[];
  // Apply even when buildProfileOpt.app.signingConfigs is empty, because DevEco Studio can resolve
  // named signingConfigs ("default" / "debug") from user-level / IDE signing stores.
  for (const product of products) {
    product.signingConfig = targetSigning;
  }
  appContext.setBuildProfileOpt(buildProfileOpt);
  console.log(
    `[hvigorfile] task=${isAppPackageBuild ? 'assembleApp' : 'assembleHap'} -> signingConfig=${targetSigning}`
  );
});

export default {
  system: appTasks, /* Built-in plugin of Hvigor. It cannot be modified. */
  plugins: []       /* Custom plugin to extend the functionality of Hvigor. */
};