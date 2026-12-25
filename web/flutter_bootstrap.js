{{flutter_js}}
{{flutter_build_config}}

// O singură variantă CanvasKit pentru toate browserele, ca să salvăm offline
// un singur fișier. Varianta mai mică merge doar în Chrome.
_flutter.loader.load({ config: { canvasKitVariant: 'full' } });
