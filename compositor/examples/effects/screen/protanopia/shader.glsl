// Simulate protanopia (red-blindness), so a red/green distinction is not the
// only cue an interface relies on. The matrix is Machado et al. 2009 at full
// severity, applied in linear light: the coefficients are derived for linear
// RGB, and applying them to sRGB values shifts every hue.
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
      0.152286 * lin.r + 1.052583 * lin.g - 0.204868 * lin.b,
      0.114503 * lin.r + 0.786281 * lin.g + 0.099216 * lin.b,
      -0.003882 * lin.r - 0.048116 * lin.g + 1.051998 * lin.b
  );
  return vec4(linearToSrgb(clamp(sim, 0.0, 1.0)), c.a);
}
