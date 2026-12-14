function seed = private_seed_()
% seed = private_seed_()
% A fresh uint32 seed for a stream, drawn from a private shuffled stream. The
% global stream is neither read nor changed. One persistent stream serves every
% open, so two streams opened in the same clock tick still get different seeds.
persistent s
if isempty(s)
    s = RandStream('mt19937ar', 'Seed', 'shuffle');
end
seed = uint32(randi(s, [0, 2^32 - 1]));
end
