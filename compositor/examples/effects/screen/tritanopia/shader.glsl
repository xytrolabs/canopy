// Simulate tritanopia (blue-blindness). Machado et al. 2009 at full severity,
// applied in linear light.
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
      1.255528 * lin.r - 0.076749 * lin.g - 0.178779 * lin.b,
      -0.078411 * lin.r + 0.930809 * lin.g + 0.147602 * lin.b,
      0.004733 * lin.r + 0.691367 * lin.g + 0.303900 * lin.b
  );
  return vec4(linearToSrgb(clamp(sim, 0.0, 1.0)), c.a);
}
