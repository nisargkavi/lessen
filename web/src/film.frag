#version 300 es
precision highp float;

uniform vec2 resolution;
uniform float time;
uniform vec3 hover; // Pointer offset in radii and spring displacement
out vec4 color;

float bell(float v) { return exp(-v*v); }

vec3 spectrum(float wave) {
    return 0.5 + 0.5 * cos(wave + vec3(0.0, 4.18879, 2.09440));
}

// Ported from the Lessen Video Metal shader.
float saturate(float value) { return clamp(value, 0.0, 1.0); }
vec3 saturate(vec3 value) { return clamp(value, 0.0, 1.0); }

vec4 soapFilm() {
    vec2 pixel = vec2(gl_FragCoord.x, resolution.y - gl_FragCoord.y);
    float radius = resolution.x * 0.402;
    vec2 center = resolution * vec2(0.5, 0.445);
    center += radius * vec2(0.018 * sin(1.9 * time), 0.031 * sin(2.1 * time));
    // Leave room for the rim even at the peak of the spring's overshoot.
    vec2 pull = hover.xy / max(1.0, length(hover.xy));
    center += radius * vec2(0.043, 0.072) * pull;
    radius *= 1.0 + 0.078 * hover.z;
    vec2 p = (pixel - center) / radius;
    float r = length(p);
    if (r > 1.1) return vec4(0.0);

    // Keep the soft surface motion of the Mac app's resting bubble.
    float a = atan(p.y, p.x);
    float surface = 1.0 + 0.012 * sin(2.0 * a + 2.4 * time)
                        + 0.007 * sin(3.0 * a - 1.9 * time)
                        + 0.004 * cos(5.0 * a + 1.5 * time);
    float facing = dot(vec2(cos(a), sin(a)), pull);
    surface += 0.018 * (2.0 * facing * facing - dot(pull, pull))
             + hover.z * (0.016 * sin(3.0 * a + 5.5 * time) + 0.010 * cos(4.0 * a - 4.5 * time));
    float d = r / surface;
    float fringe = 0.85 / radius;
    float coverage = 1.0 - smoothstep(1.0 - fringe, 1.0 + fringe, d);
    if (coverage <= 0.0) return vec4(0.0);

    // View-normal depth, distorted by a slowly advecting layer of film.
    vec2 q = p / surface;
    float z = sqrt(max(0.0, 1.0 - dot(q, q)));
    vec2 flow = vec2(sin(3.1 * q.y + 1.22 * time + 0.6 * sin(q.x * 4.0)),
                         cos(3.5 * q.x - time * 1.08 + q.y * 2.1));
    vec2 w = q + (0.108 + 0.055 * hover.z) * flow - 0.13 * hover.xy;
    float thickness = 1.95 * sin(2.7 * w.x + 1.9 * w.y - 0.84 * time)
                    + 1.44 * cos(3.3 * w.y - 1.55 * w.x + 1.15 * time)
                    + 0.90 * sin(5.1 * w.x - 2.8 * w.y + 0.78 * time);
    thickness += 0.37 * sin(6.2 * w.x + 5.1 * w.y - 1.1 * time + flow.y)
               + 0.19 * cos(10.0 * w.x - 9.2 * w.y + time + flow.x);
    float wave = 5.8 + 6.5 * (1.0 - z) + thickness * (0.41 + 0.69 * d)
               + 1.9 * w.y + 0.92 * sin(1.1 * time);
    vec3 rainbow = spectrum(wave);
    vec3 pastel = 1.0 - (1.0 - rainbow) * vec3(0.128, 0.133, 0.126);
    pastel *= vec3(1.0, 0.989, 0.994);
    pastel += 0.028 * cos(3.0 * w.y + w.x + 0.8 * time) * vec3(1, 0.68, 0.2);
    vec3 film = pastel;

    // Spectral fringes intensify at grazing angles. Leave a thin, darker
    // meniscus at the outside and two softbox reflections on the curve.
    float fresnel = pow(saturate(d), 7.5);
    vec3 fringeColor = spectrum(wave + 0.24 + 1.84 * sin(3.0 * a + time) + 2.8 * w.x);
    vec3 edge = 1.0 - vec3(0.43, 0.49, 0.40) * (1.0 - fringeColor);
    film = mix(film, edge, 0.75 * fresnel);
    film -= (0.066 + 0.19 * max(0.0, -q.y - q.x * 0.4)) * bell((d - 0.992) / 0.048);
    vec3 glint = spectrum(8.0 + 11.5 * z + 3.0 * w.x + time);
    film += (glint - 0.5) * 0.105 * bell((d - 0.867) / 0.105);
    film -= vec3(0.13,0.09,0.014) * bell((d - 0.907) / 0.108)
          * saturate(-q.y * 0.85 - q.x * 0.55 + 0.35 * sin(5.0 * a - time));
    film += 0.075 * bell((d - 0.955) / 0.023) * bell((q.x - 0.73) / 0.23);
    vec2 h = (q - vec2(-0.405, -0.33)) + 0.043 * flow - 0.09 * hover.xy;
    // A curved window reflection tracks the flow across the upper left.
    vec2 reflection = vec2(h.x + 0.33 * h.y - 0.6 * h.y * h.y, h.y);
    float shine = 1.0 - smoothstep(0.7, 1.1, length(reflection / vec2(0.053, 0.16)));
    shine += 0.45 * bell(reflection.x / 0.105) * bell(reflection.y / 0.205);
    shine += 0.32 * bell((h.x + 0.115 + h.y * 0.33) / 0.034) * bell((h.y + 0.032) / 0.094);
    shine += 0.63 * bell((d - 0.86) / 0.045) * bell((a + 0.78) / 0.29);
    shine += 0.52 * bell((d - 0.89) / 0.037) * bell((a - 1.18) / 0.42);
    film = mix(film, vec3(1.0), saturate(shine) * 0.91);
    return vec4(saturate(film) * coverage, coverage);
}

void main() { color = soapFilm(); }
