// Runs inside the original renderer module, after its real buildWorld().
// No replacement models: BufferGeometry, materials, textures and transforms come from Three.js.
async function exportAmineScene() {
  const geometries = {}, materials = {}, images = {};
  function texture(t) {
    if (!t?.image) return null;
    const key = t.image.uuid || t.source.uuid;
    if (!images[key]) {
      const c = document.createElement('canvas');
      c.width = t.image.width; c.height = t.image.height;
      c.getContext('2d').drawImage(t.image, 0, 0);
      images[key] = c.toDataURL('image/png');
    }
    return { image: key, repeat: t.repeat.toArray(), offset: t.offset.toArray() };
  }
  function material(m) {
    if (!materials[m.uuid]) materials[m.uuid] = {
      color: '#' + m.color.getHexString(), opacity: m.opacity,
      roughness: m.roughness ?? 1, metalness: m.metalness ?? 0,
      emissive: '#' + (m.emissive?.getHexString() || '000000'),
      emissive_intensity: m.emissiveIntensity ?? 0, map: texture(m.map),
      transparent: m.transparent, unshaded: !!(m.isMeshBasicMaterial || m.isSpriteMaterial),
      double_sided: m.side === THREE.DoubleSide,
    };
    return m.uuid;
  }
  function node(n) {
    const out = { name: n.name || n.type, position: n.position.toArray(),
      quaternion: n.quaternion.toArray(), scale: n.scale.toArray(), visible: n.visible,
      children: n.children.map(node), interaction: n.userData.interaction || null,
      asset: n.userData.asset?.id || null, shadow: n.castShadow };
    if (n.isMesh) {
      const g = n.geometry;
      if (!geometries[g.uuid]) geometries[g.uuid] = {
        position: Array.from(g.attributes.position.array),
        normal: g.attributes.normal ? Array.from(g.attributes.normal.array) : [],
        uv: g.attributes.uv ? Array.from(g.attributes.uv.array) : [],
        index: g.index ? Array.from(g.index.array) : [], groups: g.groups,
      };
      out.geometry = g.uuid;
      out.materials = (Array.isArray(n.material) ? n.material : [n.material]).map(material);
      if (n.isInstancedMesh) {
        const matrix = new THREE.Matrix4();
        out.instances = Array.from({length:n.count}, (_, i) => {
          n.getMatrixAt(i, matrix);
          const color = new THREE.Color();
          if (n.instanceColor) n.getColorAt(i, color);
          return {matrix:matrix.toArray(), color:n.instanceColor ? '#'+color.getHexString() : null};
        });
      }
    } else if (n.isSprite) {
      out.sprite = material(n.material);
    }
    return out;
  }
  const tree = node(world);
  await fetch('/__export', { method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ version: 1, source: 'Amine original buildWorld()',
      zones: ZONES, obstacles, geometries, materials, images, tree,
      state: { lines: state.production_lines.map(l => ({id:l.id, name:l.name})),
        stocks: state.stocks.map(s => ({sku:s.sku, name:s.name, category:s.category})) } }) });
}
