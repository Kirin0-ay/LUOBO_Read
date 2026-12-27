#version 460 core

#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;       // 0, 1: lens local size (logical px)
uniform float uLift;      // 2: 0.0 resting -> 1.0 lifted clear refractive bubble
uniform float uVelocity;  // 3: signed horizontal velocity (-1..1)
uniform float uIsDark;    // 4: 1.0 dark mode, 0.0 light mode
uniform float uPass;      // 5: 0.0 glass body, 1.0 specular caustic rim + sheen

out vec4 fragColor;

// Signed distance to a rounded capsule/pill centered at origin
float sdRoundedBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + vec2(r);
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

// Smooth normal via central differences on capsule SDF
vec2 sdNormal(vec2 p, vec2 b, float r) {
  float eps = 0.65;
  float dx = sdRoundedBox(p + vec2(eps, 0.0), b, r) - sdRoundedBox(p - vec2(eps, 0.0), b, r);
  float dy = sdRoundedBox(p + vec2(0.0, eps), b, r) - sdRoundedBox(p - vec2(0.0, eps), b, r);
  vec2 g = vec2(dx, dy);
  float len = length(g);
  return len > 1e-4 ? g / len : vec2(0.0, -1.0);
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 halfSize = uSize * 0.5;
  vec2 p = frag - halfSize;
  float radius = min(halfSize.x, halfSize.y);

  float d = sdRoundedBox(p, halfSize, radius);
  float mask = smoothstep(0.75, -0.75, d);
  if (mask <= 0.001) {
    fragColor = vec4(0.0);
    return;
  }

  // Distance inward from outer rim (0 at edge -> 1 inside flat dome)
  float bezelWidth = mix(4.0, min(radius * 0.52, 9.0), uLift);
  float edgeT = clamp(-d / max(bezelWidth, 1.0), 0.0, 1.0);
  float vNorm = clamp(frag.y / max(uSize.y, 1.0), 0.0, 1.0);
  float fresnel = pow(1.0 - edgeT, 3.0);

  if (uPass < 0.5) {
    // Pass 0: Glass body shading (borderless flat-tinted resting pill vs lifted crystal-clear lens)
    vec4 restGlass;
    if (uIsDark > 0.5) {
      float a = mix(0.28, 0.32, vNorm);
      restGlass = vec4(vec3(0.02, 0.022, 0.03) * a, a);
    } else {
      float a = mix(0.84, 0.80, vNorm);
      restGlass = vec4(vec3(1.0) * a, a);
    }

    vec3 liftedColor = vec3(1.0);
    float liftedA = mix(uIsDark > 0.5 ? 0.04 : 0.10, uIsDark > 0.5 ? 0.22 : 0.38, fresnel);
    vec4 liftedGlass = vec4(liftedColor * liftedA, liftedA);

    vec4 outCol = mix(restGlass, liftedGlass, uLift);
    fragColor = clamp(outCol, 0.0, 1.0) * mask;
    return;
  }

  // Pass 1: Dual-angle specular caustic rim + delicate top dome sheen when lifted
  vec2 n = sdNormal(p, halfSize, radius);
  vec2 lightDir1 = normalize(vec2(-0.30 + uVelocity * 0.25, -0.95));
  vec2 lightDir2 = normalize(vec2(0.32 - uVelocity * 0.20, 0.94));
  float spec1 = pow(max(dot(n, lightDir1), 0.0), 2.6);
  float spec2 = pow(max(dot(n, lightDir2), 0.0), 3.4);

  float outerRimBand = smoothstep(1.8, 0.0, -d) * smoothstep(0.0, 0.45, -d);
  float rimStrength = 0.85 * uLift;
  float topRim = outerRimBand * (0.28 + 0.72 * spec1) * rimStrength;
  float botRim = outerRimBand * (0.14 + 0.54 * spec2) * rimStrength * 0.62;
  float topSheen = smoothstep(0.48, 0.0, vNorm) * (1.0 - fresnel * 0.45) * (0.14 * uLift);

  float specA = clamp(topRim + botRim + topSheen, 0.0, 0.88);
  fragColor = clamp(vec4(vec3(1.0) * specA, specA), 0.0, 1.0) * mask;
}
