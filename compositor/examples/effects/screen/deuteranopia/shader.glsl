// Simulate deuteranopia (green-blindness), the most common form of colour
// blindness. Machado et al. 2009 at full severity, applied in linear light.
vec3 srgbToLinear(vec3 c) {
  return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
}

vec3 linearToSrgb(vec3 c) {
  return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c));
}

vec4 screen(vec2 uv) {
  vec4 c = canopy_sample(uv);
  vec3 lin = srgbToLinear(c.rgb);
  vec3 sim = vec3(
      0.367322 * lin.r + 0.860646 * lin.g - 0.227968 * lin.b,
      0.280085 * lin.r + 0.672501 * lin.g + 0.047413 * lin.b,
      -0.011820 * lin.r + 0.042940 * lin.g + 0.968881 * lin.b
  );
  return vec4(linearToSrgb(clamp(sim, 0.0, 1.0)), c.a);
}
