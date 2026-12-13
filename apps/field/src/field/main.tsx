import { createRoot } from 'react-dom/client';
import { FieldApp } from './FieldApp';
import '@landscapelogics/studio/ui/styles.css';
import '@landscapelogics/studio/ui/appearance.css';
import './field.css';
import './theme.css';
import { isNativeField } from './native';

createRoot(document.getElementById('field-root')!).render(<FieldApp />);
if (!isNativeField && 'serviceWorker' in navigator && import.meta.env.PROD) {
  window.addEventListener('load', () => {
    void navigator.serviceWorker.register('/field/sw.js', { scope: '/field/' }).catch((error) => console.error('Field offline setup:', error));
  });
}
