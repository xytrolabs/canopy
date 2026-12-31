// The whole output in greyscale. Rec. 709 luminance weights, applied in linear
// light so a saturated blue does not read darker than it looks.
vec3 srgbToLinear(vec3 c) {
  return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
}

vec3 linearToSrgb(vec3 c) {
  return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c));
}

vec4 screen(vec2 uv) {
  vec4 c = canopy_sample(uv);
  vec3 lin = srgbToLinear(c.rgb);
  float luma = dot(lin, vec3(0.2126, 0.7152, 0.0722));
  return vec4(linearToSrgb(vec3(luma)), c.a);
}
