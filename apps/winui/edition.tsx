// Landscape Logics for Windows uses windowsEdition.tsx: Google sign-in through the default browser,
// projects and clients synced to the account, the Field visits inbox and the AI designer. It also tells the native
// window when the sign-in screen is showing, so the native Home stays hidden until the account is ready.
import { useEffect } from 'react';
import type { Edition } from '@landscapelogics/studio/app/editionTypes';
import { edition as windowsEdition } from './windowsEdition';
import { setAccountGateOpen } from './hostMenu';

export const edition: Edition = {
  ...windowsEdition,
  useAccountGate() {
    const gate = windowsEdition.useAccountGate();
    const open = gate !== null;
    useEffect(() => setAccountGateOpen(open), [open]);
    return gate;
  },
};
