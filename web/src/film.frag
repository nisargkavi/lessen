#version 300 es
precision highp float;

uniform vec4 canvasInfo;
uniform vec4 motionInfo;
uniform vec2 effect;
uniform sampler2D poster;
out vec4 color;

float bell(float v) { return exp(-v*v); }

vec3 spectrum(float wave) {
    return 0.5 + 0.5 * cos(wave + vec3(0.0, 4.18879, 2.09440));
}

// Ported from the Lessen Video Metal shader.
float saturate(float value) { return clamp(value, 0.0, 1.0); }
vec3 saturate(vec3 value) { return clamp(value, 0.0, 1.0); }

vec4 soapFilm() {
    vec2 pixel = (vec2(gl_FragCoord.x, canvasInfo.y - gl_FragCoord.y) / canvasInfo.xy) * vec2(440, 304);
    float time = canvasInfo.z;
    float scale = motionInfo.x;
    float target = motionInfo.y;
    float agitation = motionInfo.z;
    float video = motionInfo.w;
    float burst = effect.x;
    float motion = effect.y;

    float radius = 94.0 * scale * (1.0 + 0.068 * target);
    vec2 center = vec2(220.0, 137.0 + 56.0 * (1.0 - scale) - 9.0 * target);
    center += motion * vec2(3.4 * sin(1.9 * time) - agitation * 12.0 * sin(2.9 * time),
                              2.5 * sin(time * 2.1) - 3.0 * agitation * cos(time * 2.7));

    vec2 shadow = pixel - vec2(220.0, 287.0 - (1.0 - scale) * 55.0);
    float penumbra = 0.052 * bell(shadow.x / (85.0 * scale)) * bell(shadow.y / (10.0 * scale));
    // Premultiplied alpha lets the background show through the shadow and rim.
    vec4 paper = vec4(0.0, 0.0, 0.0, penumbra * (1.0 - burst));
    vec2 p = (pixel - center) / radius;
    float r = length(p);
    if (r > 1.55) return paper;

    // Low harmonics model the surface tension at rest. A drop excites higher
    // modes, which die away again as the export approaches its final size.
    float a = atan(p.y, p.x);
    float ripple = 0.016 * sin(2.0 * a + 2.4 * time)
                 + 0.009 * sin(3.0 * a - 1.9 * time)
                 + 0.004 * cos(5.0 * a + 1.5 * time);
    float flex = 0.092 * cos(2.0 * a + 4.1 * time)
               + 0.081 * sin(3.0 * a - 3.4 * time)
               + 0.043 * cos(4.0 * a + 5.2 * time)
               + 0.027 * sin(5.0 * a - 3.1 * time);
    float surface = 1.0 + motion * (ripple + (agitation + 0.48 * target) * flex);
    surface += 0.24 * burst;
    float d = r / surface;
    float fringe = 440.0 / (canvasInfo.x * radius);
    float coverage = 1.0 - smoothstep(1.0 - fringe * 0.75, 1.0 + fringe * 0.75, d);
    if (burst > 0.0) {
        coverage *= smoothstep(burst * 1.3 - 0.08, burst * 1.3 + 0.015, d);
        coverage *= 1.0 - smoothstep(0.3, 1.0, burst);
    }
    if (coverage <= 0.0) return paper;

    // View-normal depth, distorted by a slowly advecting layer of film.
    vec2 q = p / surface;
    float z = sqrt(max(0.0, 1.0 - dot(q, q)));
    vec2 flow = vec2(sin(3.1 * q.y + 1.22 * time + 0.6 * sin(q.x * 4.0)),
                         cos(3.5 * q.x - time * 1.08 + q.y * 2.1));
    vec2 w = q + (0.108 + 0.026 * agitation) * flow;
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

    if (video > 0.001) {
        // Crop to fill and bend the still toward the rim like a spherical lens.
        vec2 crop = min(vec2(1), vec2(1.0 / canvasInfo.w, canvasInfo.w));
        vec2 uv = 0.5 + 0.5 * crop * (q * (0.78 + 0.22 * (1.0 - z)) + 0.012 * flow);
        vec3 photo = texture(poster, uv).rgb;
        film = mix(film, photo * 0.83 + pastel * 0.17, video * (0.93 - 0.50 * pow(d, 4.0)));
    }

    // Spectral fringes intensify at grazing angles. Leave a thin, darker
    // meniscus at the outside and two softbox reflections on the curve.
    float fresnel = pow(saturate(d), 7.5);
    vec3 fringeColor = spectrum(wave + 0.24 + 1.84 * sin(3.0 * a + time) + 2.8 * w.x);
    vec3 edge = 1.0 - vec3(0.43, 0.49, 0.40) * (1.0 - fringeColor);
    film = mix(film, edge, (0.75 + video * 0.14) * fresnel);
    film -= (0.066 + 0.19 * max(0.0, -q.y - q.x * 0.4)) * bell((d - 0.992) / 0.048);
    vec3 glint = spectrum(8.0 + 11.5 * z + 3.0 * w.x + time);
    film += (glint - 0.5) * 0.105 * bell((d - 0.867) / 0.105);
    film -= vec3(0.13,0.09,0.014) * bell((d - 0.907) / 0.108)
          * saturate(-q.y * 0.85 - q.x * 0.55 + 0.35 * sin(5.0 * a - time));
    film += 0.075 * bell((d - 0.955) / 0.023) * bell((q.x - 0.73) / 0.23);
    vec2 h = (q - vec2(-0.405, -0.33)) + 0.043 * flow;
    float shine = bell((h.x + 0.29 * h.y) / 0.095) * bell(h.y / 0.175);
    shine += 0.32 * bell((h.x + 0.115 + h.y * 0.33) / 0.034) * bell((h.y + 0.032) / 0.094);
    shine += 0.63 * bell((d - 0.86) / 0.045) * bell((a + 0.78) / 0.29);
    shine += 0.52 * bell((d - 0.89) / 0.037) * bell((a - 1.18) / 0.42);
    film = mix(film, vec3(1.0), saturate(shine) * 0.91);
    return mix(paper, vec4(saturate(film), 1.0), coverage);
}

void main() { color = soapFilm(); }
