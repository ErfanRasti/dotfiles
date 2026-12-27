// rofi's surface covers the output between bar and dock and is clear around its window.
// Noctalia's panels are smaller, and a frozen screenshot has solid corners.
vec4 animation(vec2 uv) {
  bool opening = umbriel_direction > 0.0;
  if (umbriel_size.x < 900.0 || umbriel_size.y < 400.0 || umbriel_sample(vec2(0.01)).a > 0.0)
    return opening ? umbriel_sample(uv) : vec4(0.0);
  float shown = opening ? umbriel_clamped_progress : 1.0 - umbriel_clamped_progress;
  return umbriel_sample((uv - 0.5) / mix(0.9, 1.0, shown) + 0.5) * shown;
}
